import { lookup as dnsLookup } from 'node:dns';
import { request as httpRequest } from 'node:http';
import type { IncomingMessage, RequestOptions } from 'node:http';
import { request as httpsRequest } from 'node:https';
import { BlockList, isIP, isIPv4 } from 'node:net';
import type { LookupFunction } from 'node:net';
import { networkInterfaces } from 'node:os';
import { pipeline } from 'node:stream';
import type { Readable } from 'node:stream';
import { createBrotliDecompress, createGunzip, createInflate } from 'node:zlib';

import { ErrorCode, ProtocolError } from './protocol.ts';

/**
 * Ruft für die Webapp fremde Seiten ab, um Rezepte und Bilder zu übernehmen:
 * Browser erlauben das nicht. Damit sich der Server nicht als Zugang zum internen Netz
 * oder als allgemeiner Proxy missbrauchen lässt:
 *  * nur öffentliche Adressen außerhalb des eigenen Netzes, geprüft an der IP, mit der die Verbindung
 *    wirklich entsteht (auch nach Weiterleitungen und bei wechselndem DNS),
 *  * nur http/https auf den üblichen Ports, ohne Zugangsdaten oder Cookies,
 *  * begrenzt in Größe, Dauer und Zahl gleichzeitiger Abrufe,
 *  * zurück kommen nur die JSON-LD-Blöcke einer Seite, die Tags ihrer Bilder
 *    bzw. ein Bild.
 */

const MAX_PAGE_BYTES = 5 * 1024 * 1024;
const MAX_IMAGE_BYTES = 2.5 * 1024 * 1024;
const MAX_LD_CHARS = 512 * 1024;
const MAX_TAG_CHARS = 256 * 1024;
const MAX_REDIRECTS = 5;
/** Kürzer als HELLO_TIMEOUT_MS, das während eines Abrufs läuft. */
const TIMEOUT_MS = 8000;
const MAX_ACTIVE = 8;

const blocked = new BlockList();
for (const net of [
  '0.0.0.0/8', '10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16', '172.16.0.0/12',
  '192.0.0.0/24', '192.0.2.0/24', '192.88.99.0/24', '192.168.0.0/16', '198.18.0.0/15',
  '198.51.100.0/24', '203.0.113.0/24', '224.0.0.0/4', '240.0.0.0/4',
]) {
  const [addr = '', bits] = net.split('/');
  blocked.addSubnet(addr, Number(bits), 'ipv4');
}
// In 2000::/3: Protokolle und Tunnel (2001::/23, 6to4) und Dokumentation.
for (const [addr, bits] of [['2001::', 23], ['2001:db8::', 32], ['2002::', 16], ['3fff::', 20]] as const) {
  blocked.addSubnet(addr, bits, 'ipv6');
}
const globalV6 = new BlockList();
globalV6.addSubnet('2000::', 3, 'ipv6');

/**
 * Netze, in denen der Server selbst steht. Mit IPv6 haben auch Geräte im
 * Heimnetz öffentliche Adressen; vor Zugriffen von außen schützt sie nur die
 * Firewall, hinter der der Server steht. Ein Anschluss bekommt oft ein ganzes
 * /56. Jedes Mal neu, weil sich die Adressen ändern können.
 */
export function ownNetworks(interfaces = networkInterfaces()): BlockList {
  const own = new BlockList();
  for (const { address, family, cidr } of Object.values(interfaces).flatMap((i) => i ?? [])) {
    const v6 = family === 'IPv6';
    const bits = Number(cidr?.split('/')[1] ?? (v6 ? 128 : 32));
    own.addSubnet(address.replace(/%.*$/, ''), v6 ? Math.min(bits, 56) : bits, v6 ? 'ipv6' : 'ipv4');
  }
  return own;
}

const isForeign = (ip: string) => isPublicAddress(ip) && !ownNetworks().check(ip, isIPv4(ip) ? 'ipv4' : 'ipv6');

/** Gehört [ip] ins öffentliche Internet? */
export function isPublicAddress(ip: string): boolean {
  if (isIPv4(ip)) return !blocked.check(ip, 'ipv4');
  return isIP(ip) === 6 && globalV6.check(ip, 'ipv6') && !blocked.check(ip, 'ipv6');
}

const failed = (message: string) => new ProtocolError(ErrorCode.fetchFailed, message);
const unreachable = () => failed('Die Seite ist nicht erreichbar.');

/** Löst Namen auf wie Node, aber nur zu erlaubten Adressen. */
const guardedLookup = (allowed: (ip: string) => boolean): LookupFunction => (host, options, callback) => {
  dnsLookup(host, { ...options, all: true }, (err, addresses) => {
    if (err) return callback(err, '', 0);
    const first = addresses[0];
    if (!first || !addresses.every((a) => allowed(a.address))) {
      return callback(new Error('Adresse nicht erlaubt'), '', 0);
    }
    if (options.all) callback(null, addresses);
    else callback(null, first.address, first.family);
  });
};

function check(url: URL, ports: readonly string[], allowed: (ip: string) => boolean): void {
  if (url.protocol !== 'http:' && url.protocol !== 'https:') throw failed('Das ist kein Link zu einer Webseite.');
  if (url.username || url.password || !ports.includes(url.port)) throw unreachable();
  // Bei einer IP als Host fragt Node die Namensauflösung nicht.
  const host = url.hostname.replace(/^\[|\]$/g, '');
  if (isIP(host) && !allowed(host)) throw unreachable();
}

function open(url: URL, options: RequestOptions): Promise<IncomingMessage> {
  return new Promise((resolve, reject) => {
    const req = (url.protocol === 'https:' ? httpsRequest : httpRequest)(url, options, resolve);
    req.on('error', reject);
    req.end();
  });
}

const DECODERS: Record<string, () => NodeJS.ReadWriteStream> = {
  gzip: createGunzip,
  'x-gzip': createGunzip,
  deflate: createInflate,
  br: createBrotliDecompress,
};

/** Liest entpackt höchstens [max] Bytes. */
async function read(res: IncomingMessage, max: number): Promise<Buffer> {
  const encoding = (res.headers['content-encoding'] ?? 'identity').trim().toLowerCase();
  let body: Readable = res;
  if (encoding !== 'identity') {
    const decoder = DECODERS[encoding]?.();
    if (!decoder) throw unreachable();
    // Fehler kommen unten beim Lesen an.
    body = pipeline(res, decoder, () => {}) as unknown as Readable;
  }
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of body) {
    size += (chunk as Buffer).length;
    if (size > max) throw failed('Die Seite ist zu groß.');
    chunks.push(chunk as Buffer);
  }
  return Buffer.concat(chunks);
}

/** JSON-LD-Blöcke einer Seite. Ohne Regex über alles: Die Seite ist fremd und kann groß sein. */
export function jsonLdBlocks(html: string): string[] {
  const out: string[] = [];
  // Nicht toLowerCase(): Das ändert bei manchen Zeichen die Länge.
  const lower = html.replace(/[A-Z]+/g, (s) => s.toLowerCase());
  let size = 0;
  for (let at = 0; ; ) {
    const start = lower.indexOf('<script', at);
    const tagEnd = start < 0 ? -1 : lower.indexOf('>', start);
    const end = tagEnd < 0 ? -1 : lower.indexOf('</script', tagEnd);
    if (end < 0) return out;
    if (lower.slice(start, tagEnd).includes('application/ld+json')) {
      size += end - tagEnd;
      if (size > MAX_LD_CHARS) return out;
      out.push(html.slice(tagEnd + 1, end));
    }
    at = end;
  }
}

/**
 * Tags, in denen eine Seite ihre Bilder nennt. Auswerten muss sie die App
 * (app/lib/recipe_import/page_images.dart). Jede Stelle wird höchstens einmal
 * gelesen, auch bei kaputten Seiten.
 */
export function imageTags(html: string): string[] {
  const out: string[] = [];
  const start = /<(?:img|meta|base)\s/gi;
  let size = 0;
  for (let m = start.exec(html); m; m = start.exec(html)) {
    const end = tagEnd(html, start.lastIndex);
    if (end < 0) break;
    start.lastIndex = end;
    // Sehr lange enthalten das Bild selbst (data:).
    if (end - m.index > 8000) continue;
    const tag = html.slice(m.index, end);
    if (/^<meta/i.test(tag) && !/image/i.test(tag)) continue;
    size += tag.length;
    if (size > MAX_TAG_CHARS) break;
    out.push(tag);
  }
  return out;
}

/** Hinter das `>` des Tags; eines in Anführungszeichen beendet ihn nicht. */
function tagEnd(html: string, from: number): number {
  const part = />|=\s*(["'])/g;
  part.lastIndex = from;
  for (let m = part.exec(html); m; m = part.exec(html)) {
    if (!m[1]) return part.lastIndex;
    const close = html.indexOf(m[1], part.lastIndex);
    if (close < 0) return -1;
    part.lastIndex = close + 1;
  }
  return -1;
}

function decode(body: Buffer, contentType: string): string {
  const charset = /charset\s*=\s*"?([\w-]+)/i.exec(contentType)?.[1] ?? 'utf-8';
  try {
    return new TextDecoder(charset).decode(body);
  } catch {
    return new TextDecoder().decode(body);
  }
}

interface Page {
  body: Buffer;
  type: string;
  /** Nach Weiterleitungen. */
  url: string;
}

export interface WebFetcherOptions {
  /** Nur für Tests: andere Adressen und Ports. */
  allowed?: (ip: string) => boolean;
  ports?: readonly string[];
}

export class WebFetcher {
  private active = 0;
  private readonly allowed: (ip: string) => boolean;
  private readonly ports: readonly string[];

  constructor(options: WebFetcherOptions = {}) {
    this.allowed = options.allowed ?? isForeign;
    // Leer = Standard des Protokolls.
    this.ports = options.ports ?? ['', '80', '443'];
  }

  async recipe(url: string): Promise<{ blocks: string[] }> {
    const { body, type } = await this.fetch(url, MAX_PAGE_BYTES);
    if (!/html/i.test(type)) throw failed('Das ist kein Link zu einer Webseite.');
    return { blocks: jsonLdBlocks(decode(body, type)) };
  }

  /** Wo die Seite Bilder nennt; führt der Link selbst zu einem Bild, dieses. */
  async images(link: string): Promise<{ url: string; blocks: string[]; tags: string[]; data?: string }> {
    const { body, type, url } = await this.fetch(link, MAX_PAGE_BYTES);
    if (/^image\//i.test(type)) return { url, blocks: [], tags: [], data: body.toString('base64') };
    if (!/html/i.test(type)) throw failed('Das ist kein Link zu einer Webseite.');
    const html = decode(body, type);
    return { url, blocks: jsonLdBlocks(html), tags: imageTags(html) };
  }

  async image(url: string): Promise<{ data: string }> {
    const { body, type } = await this.fetch(url, MAX_IMAGE_BYTES);
    if (!/^image\//i.test(type)) throw failed('Das ist kein Bild.');
    return { data: body.toString('base64') };
  }

  private async fetch(link: string, max: number): Promise<Page> {
    if (this.active >= MAX_ACTIVE) {
      throw new ProtocolError(ErrorCode.rateLimited, 'Der Server ist gerade beschäftigt. Bitte gleich noch einmal.');
    }
    this.active++;
    const abort = new AbortController();
    const timer = setTimeout(() => abort.abort(), TIMEOUT_MS);
    try {
      return await this.follow(link, max, abort.signal);
    } catch (e) {
      // Keine Einzelheiten nach außen, sie verrieten etwas über das Netz.
      throw e instanceof ProtocolError ? e : unreachable();
    } finally {
      clearTimeout(timer);
      // Schließt auch Verbindungen, deren Antwort nicht gelesen wurde.
      abort.abort();
      this.active--;
    }
  }

  private async follow(link: string, max: number, signal: AbortSignal): Promise<Page> {
    let url = new URL(link);
    for (let i = 0; i <= MAX_REDIRECTS; i++) {
      check(url, this.ports, this.allowed);
      const res = await open(url, {
        signal,
        agent: false,
        lookup: guardedLookup(this.allowed),
        headers: {
          'user-agent': 'Mozilla/5.0 (compatible; TarnoLink)',
          accept: 'text/html,image/*;q=0.9,*/*;q=0.5',
          'accept-language': 'de,en;q=0.5',
          'accept-encoding': 'gzip, br',
        },
      });
      // Bricht der Abruf ab, während niemand liest, darf das nicht den Prozess beenden.
      res.on('error', () => {});
      const status = res.statusCode ?? 0;
      if (status >= 300 && status < 400 && res.headers.location) {
        url = new URL(res.headers.location, url);
        continue;
      }
      if (status !== 200) throw failed(`Die Seite lässt sich nicht abrufen (Fehler ${status}).`);
      return { body: await read(res, max), type: res.headers['content-type'] ?? '', url: url.href };
    }
    throw unreachable();
  }
}
