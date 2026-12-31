import { createHash } from 'node:crypto';
import { createServer } from 'node:http';
import type { IncomingMessage, Server, ServerResponse } from 'node:http';
import type { Duplex } from 'node:stream';
import { WebSocketServer } from 'ws';
import type { RawData, WebSocket } from 'ws';

import { Accounts } from './accounts.ts';
import type { Access, Account } from './accounts.ts';
import { ServerAuth } from './auth.ts';
import type { Config } from './config.ts';
import { IpLimiter, TokenBucket, TrustedProxies, clientIp } from './limits.ts';
import { assetLinks, relyingParty } from './passkeys.ts';
import type { RelyingParty } from './passkeys.ts';
import {
  ErrorCode,
  Op,
  PONG,
  PROTOCOL_VERSION,
  ProtocolError,
  SHARE_CHECKED,
  VAULT_DELETED,
  decodeClientMessage,
  encodeAccountOk,
  encodeAck,
  encodeAuthOk,
  encodeChallenge,
  encodeChanges,
  encodeError,
  encodePresent,
  encodeSynced,
} from './protocol.ts';
import type { ClientMessage, StoredRecord } from './protocol.ts';
import { MAX_CHECK_BOX, ShareCommands, checkBox, shareHash } from './shares.ts';
import { serverFull } from './store.ts';
import type { Store } from './store.ts';
import { serveWebApp } from './web-app.ts';
import type { WebApp } from './web-app.ts';
import { WebFetcher } from './web-fetch.ts';

/** Datensätze pro CHANGES-Nachricht beim Nachholen. */
const CATCH_UP_CHUNK = 500;
/** Obergrenze einer CHANGES-Nachricht beim Nachholen (mindestens ein Datensatz). */
const CATCH_UP_FRAME_BYTES = 1024 * 1024;
const HEARTBEAT_MS = 30_000;
/** Wie oft abgelaufene Vaults entfernt werden. */
const EXPIRE_EVERY_MS = 60 * 60 * 1000;
/** So lange gilt ein `/health`-Ergebnis, damit Abfragen die Datenbank nicht fluten. */
const HEALTH_CACHE_MS = 2000;
/**
 * Abrufe freigegebener Listen je Adresse: so viele auf einmal, danach
 * [SHARE_READS_PER_SECOND]. Eine offene Ansicht fragt alle zehn Sekunden.
 */
const SHARE_READS = 120;
const SHARE_READS_PER_SECOND = 5;
/** Abgelehnte Upgrade-Sockets werden spätestens danach geschlossen. */
const REJECT_CLOSE_MS = 1000;
/**
 * Nachholen außerhalb der Warteschlange: Fehlen danach noch mehr Datensätze als
 * das, läuft eine weitere Runde außerhalb, bevor der Rest in der Warteschlange
 * nachgeschickt wird (höchstens [CATCH_UP_ROUNDS] Runden).
 */
const CATCH_UP_TAIL = CATCH_UP_CHUNK;
const CATCH_UP_ROUNDS = 3;
/**
 * Unbestätigte PUSHes pro Verbindung (Anzahl bzw. Bytes). Darüber wird mit
 * `rateLimited` getrennt, sonst könnte ein Client bei langsamer Datenbank
 * beliebig viel in der Warteschlange seines Vaults parken.
 */
export const MAX_QUEUED_PUSHES = 8;
export const MAX_QUEUED_PUSH_BYTES = 16 * 1024 * 1024;

/**
 * Zählt, warum Verbindungen abgelehnt oder getrennt wurden, und schreibt die
 * Summe gesammelt ins Log (höchstens eine Zeile pro Heartbeat-Intervall).
 */
export class DropStats {
  private readonly counts = new Map<string, number>();

  add(reason: string): void {
    this.counts.set(reason, (this.counts.get(reason) ?? 0) + 1);
  }

  /** Liefert die Zählerstände seit dem letzten Aufruf und setzt sie zurück. */
  take(): Record<string, number> {
    const out = Object.fromEntries(this.counts);
    this.counts.clear();
    return out;
  }

  flush(log: (line: string) => void = console.log): void {
    const parts = Object.entries(this.take()).map(([k, v]) => `${k}=${v}`);
    if (parts.length > 0) log(`Verbindungen abgelehnt/getrennt: ${parts.join(', ')}`);
  }
}

const ERROR_NAMES: Record<number, string> = Object.fromEntries(
  Object.entries(ErrorCode).map(([k, v]) => [v, k]),
);

/**
 * Die Vault-ID wird nur gehasht gespeichert: Wer die Datenbank liest, kann
 * damit nicht einmal Daten in einen Vault schreiben.
 */
export function vaultHash(vault: Buffer): Buffer {
  return createHash('sha256').update('tarno-link-vault').update(vault).digest();
}

/**
 * Alle Verbindungen zu einem Vault. Aufgaben eines Vaults laufen strikt
 * nacheinander. Dadurch gilt für jede Verbindung: Änderungen anderer Geräte
 * kommen in Sequenz-Reihenfolge an, und vor einem ACK sind alle kleineren
 * Sequenznummern bereits zugestellt.
 */
class Room {
  readonly id: Buffer;
  readonly key: string;
  readonly conns = new Set<Connection>();
  /** Bereich eines Kontos oder der Eltern (siehe accounts.ts), kein Vault einer Familie. */
  area = false;
  /** Konten, die die App offen haben, wie zuletzt gemeldet. */
  present = '';
  private queue: Promise<void> = Promise.resolve();
  pending = 0;

  constructor(id: Buffer) {
    this.id = id;
    this.key = id.toString('hex');
  }

  run(task: () => Promise<void>): Promise<void> {
    this.pending++;
    const next = this.queue.then(task).finally(() => this.pending--);
    this.queue = next.catch(() => {});
    return next;
  }
}

interface Connection {
  ws: WebSocket;
  room: Room | null;
  /** Nachholen abgeschlossen → erhält Änderungen anderer Geräte live. */
  live: boolean;
  /** Jemand hat die App hier gerade vor sich. */
  open: boolean;
  alive: boolean;
  tokens: number;
  refilledAt: number;
  /** Für Passkeys: unter welcher Adresse der Client den Server erreicht. */
  rp: RelyingParty;
  /** Client-IP (IPv6: /64), `undefined` wenn unbekannt → keine IP-Limits. */
  ip: string | undefined;
  helloTimer: NodeJS.Timeout | undefined;
  /** PUSHes in der Warteschlange des Vaults (laufend oder wartend) und ihre Größe. */
  queued: number;
  queuedBytes: number;
  /** Offene CHALLENGE; `null` = angemeldet (oder keine Anmeldung nötig). */
  challenge: Buffer | null;
  /** Angemeldetes Konto (siehe accounts.ts). */
  account: Account | null;
  /** Statt eines Kontos: Zugang eines Geräts wie Home Assistant. */
  access: Access | null;
  /** Kontobefehle laufen nacheinander; HELLO wartet darauf. */
  accountTask: Promise<void>;
}

export class SyncServer {
  private readonly rooms = new Map<string, Room>();
  private readonly http: Server;
  private readonly wss: WebSocketServer;
  private heartbeat: NodeJS.Timeout | undefined;
  private expiry: NodeJS.Timeout | undefined;
  private expiring: Promise<void> | null = null;
  private readonly config: Config;
  private readonly store: Store;

  private readonly web: WebApp | null;
  private readonly ipLimits: IpLimiter;
  private readonly trustedProxies: TrustedProxies;
  /** Anmeldung mit Server-Schlüssel; `null` = Server ist offen. */
  readonly auth: ServerAuth | null;
  private health: { at: number; ok: Promise<boolean> } | null = null;
  /** Laufendes Nachholen außerhalb der Warteschlangen; `close()` wartet darauf. */
  private readonly catchUps = new Set<Promise<void>>();
  /**
   * Angenommene Upgrade-Sockets bis zu ihrem Schließen. `wss.clients` enthält
   * Upgrades, die noch laufen, nicht und taugt daher nicht für `maxConnections`.
   */
  private sockets = 0;
  private warnedUnknownIp = false;
  private warnedUntrusted = false;
  readonly drops = new DropStats();
  private readonly accounts: Accounts;
  /** Abrufe freigegebener Listen je Adresse. */
  private readonly shareReads = new Map<string, TokenBucket>();

  constructor(
    config: Config,
    store: Store,
    web: WebApp | null = null,
    fetcher = new WebFetcher(),
  ) {
    this.config = config;
    this.store = store;
    this.web = web;
    this.ipLimits = new IpLimiter(config);
    this.accounts = new Accounts(store.accounts, {
      vaultHash,
      checkCapacity: (vault) => this.checkCapacity(vault),
      disconnect: (account) => this.signOut((c) => c.account?.id === account.id, 'Bitte neu anmelden'),
      disconnectAccess: (access) =>
        this.signOut((c) => c.access?.id.equals(access.id) ?? false, 'Dieser Zugang wurde zurückgezogen'),
      leaveArea: (account, vault) => {
        for (const c of [...(this.rooms.get(vault.toString('hex'))?.conns ?? [])]) {
          if (c.account?.id === account.id) this.fail(c, onlyParents());
        }
      },
      deleteVault: async (vault) => {
        const room = this.roomOf(vault);
        await room.run(() => this.deleteVault(room)).finally(() => this.dropRoomIfIdle(room));
      },
    }, fetcher, new ShareCommands(store.shares, store.accounts, vaultHash, config.maxTotalBytes));
    this.trustedProxies = new TrustedProxies(config.trustedProxies);
    this.auth = config.serverPrivateKey ? new ServerAuth(config.serverPrivateKey) : null;
    this.http = createServer((req, res) => void this.handleHttp(req, res));
    this.wss = new WebSocketServer({
      noServer: true,
      maxPayload: config.maxMessageBytes,
      // Die Nutzdaten sind verschlüsselt und lassen sich nicht komprimieren.
      perMessageDeflate: false,
    });
    this.http.on('upgrade', (req, socket, head) => {
      // Node entfernt vor 'upgrade' seinen eigenen Fehler-Listener: Ohne diesen
      // würde z. B. ein ECONNRESET beim Ablehnen den ganzen Prozess beenden.
      socket.on('error', () => socket.destroy());
      if (pathOf(req) !== '/sync') {
        this.drops.add('notFound');
        reject(socket, 'HTTP/1.1 404 Not Found\r\n\r\n');
        return;
      }
      const max = this.config.maxConnections;
      if (max > 0 && this.sockets >= max) {
        this.drops.add('serverFull');
        reject(socket, 'HTTP/1.1 503 Service Unavailable\r\nRetry-After: 30\r\n\r\n');
        return;
      }
      const ip = clientIp(req, this.config.clientIpHeader, this.trustedProxies);
      const from = req.socket.remoteAddress;
      if (!this.warnedUntrusted && this.config.clientIpHeader && from && !this.trustedProxies.has(from)) {
        this.warnedUntrusted = true;
        console.warn(
          `CLIENT_IP_HEADER ignoriert: Verbindung von ${from} steht nicht in TRUSTED_PROXIES (Proxy eintragen, falls er dort fehlt).`,
        );
      }
      if (ip === undefined) {
        if (!this.warnedUnknownIp) {
          this.warnedUnknownIp = true;
          console.warn(
            'Client-IP unbekannt: Limits pro IP greifen nicht (CLIENT_IP_HEADER setzen).',
            describeIpSources(req, this.config.clientIpHeader),
          );
        }
      } else {
        if (!this.warnedUnknownIp && !this.config.clientIpHeader && (ip === '127.0.0.1' || ip === '0:0:0:0::/64')) {
          this.warnedUnknownIp = true;
          console.warn(
            'Verbindung von localhost: Läuft der Server hinter einem Proxy, CLIENT_IP_HEADER setzen, sonst teilen sich alle Nutzer ein IP-Limit.',
            describeIpSources(req, this.config.clientIpHeader),
          );
        }
        const refused = this.ipLimits.connect(ip);
        if (refused) {
          // Ohne IP im Schlüssel: Bei vielen Adressen wüchse die Statistik sonst unbegrenzt.
          this.drops.add('ipLimit');
          reject(socket, 'HTTP/1.1 429 Too Many Requests\r\nRetry-After: 30\r\n\r\n');
          return;
        }
      }
      // Ab hier ist die Verbindung pro IP gezählt und muss wieder freigegeben werden.
      let accepted = false;
      this.sockets++;
      socket.once('close', () => {
        this.sockets--;
        if (!accepted && ip !== undefined) this.ipLimits.disconnect(ip);
      });
      this.wss.handleUpgrade(req, socket, head, (ws) => {
        accepted = true;
        this.accept(ws, ip, relyingParty(req.headers.host, this.config.androidFingerprints));
      });
    });
  }

  /** Trennt Verbindungen, deren Anmeldung nicht mehr gilt, in Familie und Bereichen. */
  private signOut(gone: (c: Connection) => boolean, message: string): void {
    for (const c of [...this.rooms.values()].flatMap((room) => [...room.conns])) {
      if (gone(c)) this.fail(c, new ProtocolError(ErrorCode.sessionInvalid, message));
    }
  }

  /** Startet den Server; gibt den tatsächlich verwendeten Port zurück. */
  listen(port = this.config.port, host = this.config.host): Promise<number> {
    return new Promise((resolve, reject) => {
      this.http.once('error', reject);
      this.http.listen(port, host, () => {
        this.http.off('error', reject);
        this.heartbeat = setInterval(() => {
          this.checkAlive();
          this.ipLimits.sweep();
          this.accounts.sweep();
          for (const [ip, b] of this.shareReads) if (b.full()) this.shareReads.delete(ip);
          this.drops.flush();
        }, HEARTBEAT_MS);
        if (this.config.vaultTtlDays > 0) {
          void this.expireVaults();
          this.expiry = setInterval(() => void this.expireVaults(), EXPIRE_EVERY_MS);
          this.expiry.unref();
        }
        const addr = this.http.address();
        resolve(typeof addr === 'object' && addr ? addr.port : port);
      });
    });
  }

  async close(): Promise<void> {
    clearInterval(this.heartbeat);
    clearInterval(this.expiry);
    this.drops.flush();
    await this.expiring;
    for (const ws of this.wss.clients) ws.close(1001, 'Server wird beendet');
    await new Promise<void>((resolve) => this.wss.close(() => resolve()));
    await new Promise<void>((resolve) => this.http.close(() => resolve()));
    this.http.closeAllConnections();
    // Laufende Datenbank-Aufgaben abschließen lassen.
    await Promise.all(this.catchUps);
    await Promise.all([...this.rooms.values()].map((r) => r.run(async () => {})));
  }

  /** Entfernt Vaults, die länger als `vaultTtlDays` niemand benutzt hat. */
  expireVaults(): Promise<void> {
    this.expiring ??= (async () => {
      try {
        const before = new Date(Date.now() - this.config.vaultTtlDays * 24 * 60 * 60 * 1000);
        // Vaults mit Verbindungen oder offenen Aufgaben bleiben, sonst finge ein
        // verbundenes Gerät unbemerkt in einer neuen Epoche an.
        const n = await this.store.expire(before, (id) => this.rooms.has(id.toString('hex')));
        if (n > 0) console.log(`${n} unbenutzte Vaults entfernt.`);
      } catch (e) {
        console.error('Fehler beim Entfernen unbenutzter Vaults:', e);
      } finally {
        this.expiring = null;
      }
    })();
    return this.expiring;
  }

  get connectionCount(): number {
    return this.wss.clients.size;
  }

  private async handleHttp(req: IncomingMessage, res: ServerResponse): Promise<void> {
    if (req.method === 'GET' && pathOf(req) === '/health') {
      if (await this.checkHealth()) send(res, 200, { status: 'ok', connections: this.connectionCount });
      else send(res, 503, { status: 'database unavailable' });
      return;
    }
    if (pathOf(req).startsWith('/share/')) {
      try {
        await this.sendShare(req, res);
      } catch (e) {
        console.error('Fehler beim Ausliefern einer Freigabe:', e);
        if (!res.headersSent) send(res, 500, { status: 'error' });
        else res.destroy();
      }
      return;
    }
    // Erlaubt der Android-App, Passkeys dieser Domain zu verwenden.
    if (req.method === 'GET' && pathOf(req) === '/.well-known/assetlinks.json') {
      const prints = this.config.androidFingerprints;
      if (prints.length > 0) return send(res, 200, assetLinks(prints));
    }
    try {
      if (this.web && (await serveWebApp(this.web, req, res))) return;
    } catch (e) {
      console.error('Fehler beim Ausliefern von Web-App:', e);
      if (!res.headersSent) send(res, 500, { status: 'error' });
      else res.destroy();
      return;
    }
    send(res, 404, { status: 'not found' });
  }

  /**
   * `GET /share/<ID>`: die verschlüsselte Liste einer Freigabe samt offenen
   * Vermerken, `POST` darauf: etwas abhaken. Ohne Konto und ohne
   * Server-Schlüssel. Wer die ID kennt, hat auch den Link.
   */
  private async sendShare(req: IncomingMessage, res: ServerResponse): Promise<void> {
    if (req.method !== 'GET' && req.method !== 'POST') return send(res, 405, { status: 'method not allowed' });
    const ip = clientIp(req, this.config.clientIpHeader, this.trustedProxies);
    if (ip !== undefined) {
      let reads = this.shareReads.get(ip);
      if (!reads) this.shareReads.set(ip, (reads = new TokenBucket(SHARE_READS, SHARE_READS_PER_SECOND)));
      if (!reads.take()) return send(res, 429, { status: 'too many requests' });
    }
    const id = /^\/share\/([0-9a-f]{32})$/.exec(pathOf(req))?.[1];
    const share = id ? await this.store.shares.get(shareHash(Buffer.from(id, 'hex'))) : null;
    if (!share) return send(res, 404, { status: 'not found' });
    if (req.method === 'POST') {
      const box = checkBox(await readBody(req, MAX_CHECK_BOX));
      if (!box) return send(res, 400, { status: 'bad request' });
      if (!share.check) return send(res, 403, { status: 'forbidden' });
      if (!(await this.store.shares.addCheck(share.id, box))) return send(res, 507, { status: 'full' });
      for (const c of this.rooms.get(share.vault.toString('hex'))?.conns ?? []) {
        if (c.live) this.sendWs(c.ws, SHARE_CHECKED);
      }
      return send(res, 200, { status: 'ok' });
    }
    const checks = await this.store.shares.checks(share.id);
    const headers = {
      etag: `"${share.rev}.${checks.length}.${checks.at(-1)?.nr ?? 0}"`,
      'cache-control': 'no-store',
      'x-robots-tag': 'noindex',
      'x-content-type-options': 'nosniff',
    };
    if (req.headers['if-none-match'] === headers.etag) {
      res.writeHead(304, headers).end();
      return;
    }
    res
      .writeHead(200, { ...headers, 'content-type': 'application/json' })
      .end(JSON.stringify({ box: share.box, checks: checks.map((c) => c.box) }));
  }

  /**
   * Datenbank erreichbar? Das Ergebnis gilt [HEALTH_CACHE_MS] lang, gleichzeitige
   * Anfragen teilen sich eine Abfrage – `/health` ist ohne Limit öffentlich.
   */
  private checkHealth(): Promise<boolean> {
    const now = Date.now();
    if (!this.health || now - this.health.at >= HEALTH_CACHE_MS) {
      this.health = {
        at: now,
        ok: this.store.ping().then(
          () => true,
          () => false,
        ),
      };
    }
    return this.health.ok;
  }

  private checkAlive(): void {
    for (const ws of this.wss.clients) {
      const conn = connOf.get(ws);
      if (!conn) continue;
      if (!conn.alive) {
        this.drops.add('heartbeatTimeout');
        ws.terminate();
        continue;
      }
      conn.alive = false;
      ws.ping();
    }
  }

  private accept(ws: WebSocket, ip: string | undefined, rp: RelyingParty): void {
    const conn: Connection = {
      ws,
      rp,
      room: null,
      live: false,
      open: false,
      alive: true,
      tokens: this.config.messagesPerSecond * 10,
      refilledAt: Date.now(),
      ip,
      helloTimer: undefined,
      queued: 0,
      queuedBytes: 0,
      challenge: this.auth?.challenge() ?? null,
      account: null,
      access: null,
      accountTask: Promise.resolve(),
    };
    if (this.config.helloTimeoutMs > 0) {
      conn.helloTimer = setTimeout(() => {
        if (!conn.room) {
          this.drops.add('helloTimeout');
          ws.close(1008, 'HELLO fehlt');
        }
      }, this.config.helloTimeoutMs);
      conn.helloTimer.unref();
    }
    connOf.set(ws, conn);
    if (conn.challenge) this.sendWs(ws, encodeChallenge(conn.challenge));
    ws.on('pong', () => (conn.alive = true));
    ws.on('message', (data, isBinary) => this.onMessage(conn, data, isBinary));
    ws.on('close', () => {
      clearTimeout(conn.helloTimer);
      if (ip !== undefined) this.ipLimits.disconnect(ip);
      this.detach(conn);
    });
    ws.on('error', () => {
      this.drops.add('socketError');
      ws.terminate();
    });
  }

  private detach(conn: Connection): void {
    const room = conn.room;
    if (!room) return;
    room.conns.delete(conn);
    conn.room = null;
    if (conn.open) this.announcePresent(room);
    this.dropRoomIfIdle(room);
  }

  /**
   * Meldet allen, die die App offen haben, wer das sonst noch hat. Hat sich
   * nichts geändert, erfährt es nur [newcomer].
   */
  private announcePresent(room: Room, newcomer?: Connection): void {
    const open = [...room.conns].filter((c) => c.live && c.open);
    const accounts = [...new Set(open.flatMap((c) => c.account?.id ?? []))].sort();
    const frame = encodePresent(accounts);
    const present = accounts.join();
    const changed = present !== room.present;
    room.present = present;
    for (const c of open) if (changed || c === newcomer) this.sendWs(c.ws, frame);
  }

  private dropRoomIfIdle(room: Room): void {
    if (room.conns.size === 0 && room.pending === 0 && this.rooms.get(room.key) === room) {
      this.rooms.delete(room.key);
    }
  }

  private onMessage(conn: Connection, data: RawData, isBinary: boolean): void {
    conn.alive = true;
    try {
      if (!isBinary) throw new ProtocolError(ErrorCode.badRequest, 'Nur Binärnachrichten');
      if (!this.takeToken(conn)) {
        throw new ProtocolError(ErrorCode.rateLimited, 'Zu viele Nachrichten');
      }
      const buf = Array.isArray(data) ? Buffer.concat(data) : Buffer.from(data as ArrayBuffer);
      if (conn.ip !== undefined && !this.ipLimits.upload(conn.ip, buf.length)) {
        throw new ProtocolError(ErrorCode.rateLimited, 'Zu viele Daten von dieser Adresse, bitte später erneut');
      }
      const msg = decodeClientMessage(buf, this.config);
      this.handle(conn, msg);
    } catch (e) {
      this.fail(conn, e);
    }
  }

  private takeToken(conn: Connection): boolean {
    const now = Date.now();
    const rate = this.config.messagesPerSecond;
    if (rate === 0) return true;
    conn.tokens = Math.min(rate * 10, conn.tokens + ((now - conn.refilledAt) / 1000) * rate);
    conn.refilledAt = now;
    if (conn.tokens < 1) return false;
    conn.tokens--;
    return true;
  }

  private fail(conn: Connection, e: unknown): void {
    if (e instanceof ProtocolError) {
      this.drops.add(`error:${ERROR_NAMES[e.code] ?? e.code}`);
      this.sendWs(conn.ws, encodeError(e.code, e.message));
    } else {
      this.drops.add('error:internal');
      console.error('Interner Fehler:', e);
      this.sendWs(conn.ws, encodeError(ErrorCode.internal, 'Interner Fehler'));
    }
    conn.ws.close(1008);
  }

  private handle(conn: Connection, msg: ClientMessage): void {
    switch (msg.op) {
      case Op.ping:
        this.sendWs(conn.ws, PONG);
        return;
      case Op.presence: {
        const room = this.requireRoom(conn);
        if (conn.open === msg.open) return;
        conn.open = msg.open;
        // Vor dem Ende des Nachholens ist noch nicht geprüft, ob das Konto hierher gehört.
        if (conn.live) this.announcePresent(room, conn);
        return;
      }
      case Op.auth: {
        const nonce = conn.challenge;
        if (!this.auth || !nonce) throw new ProtocolError(ErrorCode.badRequest, 'Keine Anmeldung offen');
        const proof = this.auth.verify(nonce, msg.ephPub, msg.mac);
        if (!proof) throw new ProtocolError(ErrorCode.authFailed, 'Der Server-Schlüssel ist falsch');
        conn.challenge = null;
        this.sendWs(conn.ws, encodeAuthOk(proof));
        return;
      }
      case Op.account:
        this.requireServerKey(conn);
        // Anmelden darf dauern, etwa bei langsamer Datenbank.
        conn.helloTimer?.refresh();
        conn.accountTask = conn.accountTask.then(async () => {
          if (conn.ws.readyState !== conn.ws.OPEN) return;
          try {
            this.sendWs(conn.ws, encodeAccountOk(await this.accounts.handle(conn, msg.request)));
          } catch (e) {
            this.fail(conn, e);
          }
        });
        return;
      case Op.hello:
        this.hello(conn, msg.version, msg.vault, msg.lastSeq);
        return;
      case Op.push: {
        const room = this.requireRoom(conn);
        const { reqId, records } = msg;
        const bytes = records.reduce((sum, r) => sum + r.key.length + r.data.length, 0);
        // Ein einzelner PUSH geht immer, auch wenn er größer als das Byte-Limit ist.
        if (
          conn.queued >= MAX_QUEUED_PUSHES ||
          (conn.queued > 0 && conn.queuedBytes + bytes > MAX_QUEUED_PUSH_BYTES)
        ) {
          throw new ProtocolError(ErrorCode.rateLimited, 'Zu viele unbestätigte Änderungen');
        }
        conn.queued++;
        conn.queuedBytes += bytes;
        // Bei geschlossener Verbindung entfällt die Aufgabe samt Freigabe – egal.
        this.runIn(conn, room, async () => {
          try {
            const first = await this.store.put(room.id, records, {
              maxRecords: this.config.maxVaultRecords,
              maxBytes: this.config.maxVaultBytes,
              maxTotalBytes: this.config.maxTotalBytes,
              maxVaults: room.area ? 0 : this.config.maxVaults,
            });
            if (first === null) {
              this.sendWs(conn.ws, VAULT_DELETED);
              return;
            }
            const stored: StoredRecord[] = records.map((r, i) => ({ ...r, seq: first + i }));
            const frame = encodeChanges(stored);
            for (const other of room.conns) {
              if (other !== conn && other.live) this.sendWs(other.ws, frame);
            }
            this.sendWs(conn.ws, encodeAck(reqId, first));
          } finally {
            conn.queued--;
            conn.queuedBytes -= bytes;
          }
        });
        return;
      }
      case Op.deleteVault: {
        const room = this.requireRoom(conn);
        this.runIn(conn, room, async () => {
          // Bei Familien mit Konten geht das nur über das letzte Konto, bei
          // Bereichen nur zusammen mit ihrem Besitzer.
          if (room.area) throw new ProtocolError(ErrorCode.forbidden, 'Dieser Bereich lässt sich nicht löschen');
          if ((await this.store.accounts.members(room.id)).length > 0) {
            throw new ProtocolError(ErrorCode.forbidden, 'Diese Familie hat noch Mitglieder');
          }
          await this.deleteVault(room);
          if (!room.conns.has(conn)) {
            this.sendWs(conn.ws, VAULT_DELETED);
            conn.ws.close(1000);
          }
        });
        return;
      }
    }
  }

  /** Nur in der Warteschlange von [room] aufrufen. */
  private async deleteVault(room: Room): Promise<void> {
    await this.store.deleteVault(room.id);
    for (const c of [...room.conns]) {
      this.sendWs(c.ws, VAULT_DELETED);
      c.ws.close(1000);
    }
  }

  /** Server voll oder `NEW_FAMILIES=off`: neue (und leere) Vaults abweisen. */
  private async checkCapacity(vault: Buffer): Promise<void> {
    const max = this.config.maxVaults;
    if (max === 0 && this.config.newFamilies) return;
    const known = await this.store.head(vault);
    // Eine Familie mit Mitgliedern gibt es schon, auch wenn sie noch nichts
    // hochgeladen hat. Ein Sync von vor den Konten bleibt ebenfalls erlaubt.
    if (
      !this.config.newFamilies &&
      (known.seq === 0 || known.deleted) &&
      (await this.store.accounts.members(vault)).length === 0
    ) {
      throw new ProtocolError(
        ErrorCode.forbidden,
        'Auf diesem Server lassen sich keine neuen Familien anlegen. Mit einer Einladung kannst du einer bestehenden beitreten.',
      );
    }
    if (max === 0) return;
    if (known.seq === 0 && !known.deleted && (await this.store.vaultCount()) >= max) throw serverFull();
  }

  private requireServerKey(conn: Connection): void {
    if (!conn.challenge) return;
    throw new ProtocolError(
      ErrorCode.authRequired,
      'Dieser Server verlangt einen Server-Schlüssel (bei der Anmeldung unter „Server“ eintragen)',
    );
  }

  private roomOf(id: Buffer): Room {
    const key = id.toString('hex');
    let room = this.rooms.get(key);
    if (!room) {
      room = new Room(id);
      this.rooms.set(key, room);
    }
    return room;
  }

  private requireRoom(conn: Connection): Room {
    if (!conn.room) throw new ProtocolError(ErrorCode.badRequest, 'HELLO fehlt');
    return conn.room;
  }

  private hello(conn: Connection, version: number, vault: Buffer, lastSeq: number): void {
    if (conn.room) throw new ProtocolError(ErrorCode.badRequest, 'HELLO doppelt');
    this.requireServerKey(conn);
    if (version !== PROTOCOL_VERSION) {
      throw new ProtocolError(ErrorCode.unsupportedVersion, `Protokoll ${version} unbekannt`);
    }
    const room = this.roomOf(vaultHash(vault));
    const max = this.config.maxConnectionsPerVault;
    if (max > 0 && room.conns.size >= max) {
      this.dropRoomIfIdle(room);
      throw new ProtocolError(ErrorCode.tooManyConnections, 'Zu viele Geräte verbunden');
    }
    conn.room = room;
    room.conns.add(conn);
    clearTimeout(conn.helloTimer);
    const r = room;
    // Erst anmelden, dann in die Warteschlange: Sonst hielte eine langsame
    // Anmeldung die anderen Geräte auf.
    void conn.accountTask.then(() => this.openVault(conn, r, lastSeq));
  }

  private openVault(conn: Connection, r: Room, lastSeq: number): void {
    // Nur den Stand lesen geht in die Warteschlange. Das eigentliche Nachholen
    // läuft außerhalb, sonst hielte ein langsamer Client PUSH/ACK aller
    // anderen Geräte des Vaults auf.
    this.runIn(conn, r, async () => {
      // Neue (und leere) Vaults schon hier abweisen, nicht erst beim ersten
      // PUSH – so erfährt es der Nutzer beim Einrichten. Gelöschte erfahren
      // unten, dass sie gelöscht sind; Bereiche zählen nicht.
      const area = await this.store.accounts.areaMembers(r.id);
      r.area = area !== null;
      if (!r.area && !(await this.store.head(r.id)).deleted) await this.checkCapacity(r.id);
      // Hat die Familie Konten, kommen nur sie und ihre Zugänge an die Daten, an
      // einen Bereich nur, wer dafür berechtigt ist. Eben erst entfernte Konten fallen hier
      // auf, weil frisch gelesen wird.
      const members = area ?? (await this.store.accounts.members(r.id)).map((m) => m.id);
      const allowed =
        members.includes(conn.account?.id ?? '') ||
        (conn.access !== null && (await this.accounts.accessMay(conn.access, r.id)));
      if ((area || members.length > 0) && !allowed) {
        // Ein Elternteil, das jetzt Kind ist, bleibt sonst angemeldet.
        const demoted = area && conn.account && (await this.store.accounts.byId(conn.account.id))?.role === 'child';
        throw demoted ? onlyParents() : new ProtocolError(ErrorCode.sessionInvalid, 'Bitte neu anmelden');
      }
      // Erst anlegen, dann lesen: So trägt schon das erste SYNCED die Epoche,
      // die auch nach dem ersten PUSH noch gilt.
      await this.store.touch(r.id);
      const head = await this.store.head(r.id);
      if (head.deleted) {
        this.sendWs(conn.ws, VAULT_DELETED);
        conn.ws.close(1000);
        return;
      }
      this.track(this.catchUp(conn, r, lastSeq, head.seq));
    });
  }

  private track(task: Promise<void>): void {
    this.catchUps.add(task);
    void task.finally(() => this.catchUps.delete(task));
  }

  /**
   * Holt bis [target] außerhalb der Warteschlange nach (ggf. in mehreren
   * Runden, falls währenddessen viel dazukam). Den Rest schickt ein letzter
   * Schritt in der Warteschlange, der auch SYNCED sendet und die Verbindung
   * live schaltet: Dazwischen kann kein PUSH laufen, also geht keine Änderung
   * verloren und keine kommt doppelt oder außer der Reihe.
   */
  private async catchUp(conn: Connection, room: Room, lastSeq: number, target: number): Promise<void> {
    try {
      let after = lastSeq;
      for (let round = 0; round < CATCH_UP_ROUNDS; round++) {
        const reached = await this.sendChanges(conn, room, after, target);
        if (reached === null) return;
        after = reached;
        // Gelöschte Vaults haben keine Datensätze mehr; das klärt der letzte Schritt.
        const head = await this.store.head(room.id);
        if (head.deleted || head.seq - after <= CATCH_UP_TAIL) break;
        target = head.seq;
      }
      this.runIn(conn, room, async () => {
        const head = await this.store.head(room.id);
        if (head.deleted) {
          this.sendWs(conn.ws, VAULT_DELETED);
          conn.ws.close(1000);
          return;
        }
        if ((await this.sendChanges(conn, room, after, head.seq)) === null) return;
        this.sendWs(conn.ws, encodeSynced(head.seq, head.epoch));
        conn.live = true;
        if (conn.open && conn.room === room) this.announcePresent(room, conn);
      });
    } catch (e) {
      this.fail(conn, e);
    }
  }

  /**
   * Sendet die Datensätze mit `after < seq <= upTo` in Sequenz-Reihenfolge.
   * Liefert die zuletzt erreichte Sequenznummer bzw. `null`, wenn die
   * Verbindung dabei verloren ging oder den Raum verlassen hat.
   */
  private async sendChanges(conn: Connection, room: Room, after: number, upTo: number): Promise<number | null> {
    while (after < upTo) {
      if (conn.room !== room) return null;
      const chunk = (await this.store.changesSince(room.id, after, CATCH_UP_CHUNK)).filter((c) => c.seq <= upTo);
      if (chunk.length === 0) break;
      // Jede Nachricht erst senden, wenn die vorige beim Socket angekommen ist:
      // Ein Client, der nicht liest, kann so nicht den ganzen Vault in den
      // Arbeitsspeicher des Servers ziehen.
      for (const frame of framesOf(chunk)) {
        if (!(await this.sendFlushed(conn.ws, frame))) return null;
      }
      after = chunk[chunk.length - 1]!.seq;
    }
    return conn.room === room ? after : null;
  }

  /**
   * Sendet [data], solange der Client mitliest. Stauen sich mehr als
   * `maxSendBufferBytes` ungelesene Daten, wird die Verbindung getrennt; der
   * Client holt nach dem Wiederverbinden per HELLO nach.
   */
  private sendWs(ws: WebSocket, data: Buffer): void {
    if (ws.readyState !== ws.OPEN) return;
    const max = this.config.maxSendBufferBytes;
    if (max > 0 && ws.bufferedAmount > max) {
      this.drops.add('sendBufferFull');
      ws.terminate();
      return;
    }
    ws.send(data, { binary: true });
  }

  /**
   * Sendet [data] und wartet, bis die Nachricht an den Socket übergeben ist.
   * Liest der Client länger als `sendStallTimeoutMs` nicht, wird getrennt.
   * Liefert `false`, wenn die Verbindung dabei verloren ging.
   */
  private sendFlushed(ws: WebSocket, data: Buffer): Promise<boolean> {
    if (ws.readyState !== ws.OPEN) return Promise.resolve(false);
    return new Promise((resolve) => {
      let timer: NodeJS.Timeout | undefined;
      const done = (ok: boolean) => {
        clearTimeout(timer);
        ws.off('close', onClose);
        resolve(ok && ws.readyState === ws.OPEN);
      };
      const onClose = () => done(false);
      ws.once('close', onClose);
      const stall = this.config.sendStallTimeoutMs;
      if (stall > 0) {
        timer = setTimeout(() => {
          this.drops.add('sendStalled');
          ws.terminate();
        }, stall);
      }
      ws.send(data, { binary: true }, (err) => done(!err));
    });
  }

  /** Führt [task] in der Warteschlange des Vaults aus, solange die Verbindung offen ist. */
  private runIn(conn: Connection, room: Room, task: () => Promise<void>): void {
    room
      .run(async () => {
        if (conn.ws.readyState !== conn.ws.OPEN) return;
        await task();
      })
      .catch((e) => this.fail(conn, e))
      .finally(() => this.dropRoomIfIdle(room));
  }
}

function onlyParents(): ProtocolError {
  return new ProtocolError(ErrorCode.forbidden, 'Das dürfen nur Elternteile');
}

const connOf = new WeakMap<WebSocket, Connection>();

/**
 * Was der Server über die Herkunft einer Anfrage weiß – für die Warnung,
 * wenn die Client-IP fehlt: Socket-Adresse, eingestellter Header und alle
 * Header, die typischerweise die Client-IP tragen, sowie die Namen aller
 * übrigen Header (ohne Werte).
 */
export function describeIpSources(req: IncomingMessage, header: string): string {
  const ipHeader = /forwarded|real-ip|client-ip|connecting-ip|client-addr/i;
  const ipHeaders: string[] = [];
  const others: string[] = [];
  for (const [name, value] of Object.entries(req.headers)) {
    if (ipHeader.test(name)) ipHeaders.push(`${name}=${String(value)}`);
    else others.push(name);
  }
  return [
    `Socket: ${req.socket.remoteAddress ?? '–'}`,
    `CLIENT_IP_HEADER: ${header || '–'}`,
    `IP-Header: ${ipHeaders.join(', ') || '–'}`,
    `weitere Header: ${others.join(', ') || '–'}`,
  ].join('; ');
}

/**
 * Lehnt ein Upgrade ab. Upgrade-Sockets sind halboffen (`allowHalfOpen`) und
 * blieben nach `end()` offen, solange der Client nicht selbst schließt.
 */
function reject(socket: Duplex, response: string): void {
  socket.end(response);
  const timer = setTimeout(() => socket.destroy(), REJECT_CLOSE_MS);
  timer.unref();
  socket.once('close', () => clearTimeout(timer));
}

/** Leer, wenn die Adresse ungültig ist, etwa `//`. */
function pathOf(req: IncomingMessage): string {
  return URL.parse(req.url ?? '/', 'http://x')?.pathname ?? '';
}

/** Liest höchstens [max] Bytes, bei mehr kommt ein zu langer Text zurück. */
async function readBody(req: IncomingMessage, max: number): Promise<string> {
  let body = '';
  for await (const chunk of req.setEncoding('latin1')) {
    body += chunk;
    if (body.length > max) break;
  }
  return body;
}

function send(res: ServerResponse, status: number, body: unknown): void {
  res.writeHead(status, { 'content-type': 'application/json', 'cache-control': 'no-store' });
  res.end(JSON.stringify(body));
}

/** Teilt [records] in CHANGES-Nachrichten von höchstens [CATCH_UP_FRAME_BYTES]. */
function* framesOf(records: StoredRecord[]): Generator<Buffer> {
  let start = 0;
  let bytes = 0;
  for (let i = 0; i < records.length; i++) {
    const size = records[i]!.data.length + 32;
    if (i > start && bytes + size > CATCH_UP_FRAME_BYTES) {
      yield encodeChanges(records.slice(start, i));
      start = i;
      bytes = 0;
    }
    bytes += size;
  }
  if (start < records.length) yield encodeChanges(records.slice(start));
}
