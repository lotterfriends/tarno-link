import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import type { IncomingMessage, ServerResponse } from 'node:http';
import type { AddressInfo } from 'node:net';
import { after, before, describe, test } from 'node:test';
import { gzipSync } from 'node:zlib';

import { WebFetcher, imageTags, isPublicAddress, jsonLdBlocks, ownNetworks } from '../src/web-fetch.ts';

test('Nur öffentliche Adressen', () => {
  for (const ip of ['93.184.216.34', '8.8.8.8', '2606:4700::1111']) assert.ok(isPublicAddress(ip), ip);
  for (const ip of [
    '127.0.0.1', '10.1.2.3', '172.31.0.1', '192.168.1.1', '169.254.169.254', '100.64.0.1', '0.0.0.0', '224.0.0.1',
    '255.255.255.255', '::1', '::', 'fe80::1', 'fd00::1', '::ffff:127.0.0.1', '::ffff:10.0.0.1', '64:ff9b::a00:1',
    '2002:7f00:1::', '2001:db8::1', 'quatsch',
  ]) {
    assert.ok(!isPublicAddress(ip), ip);
  }
});

test('Nachbarn im eigenen Netz erkennen', () => {
  const own = ownNetworks({
    eth0: [
      { address: '2a02:1:2:301::5', cidr: '2a02:1:2:301::5/64', family: 'IPv6', netmask: '', mac: '', internal: false, scopeid: 0 },
      { address: '91.0.0.5', cidr: '91.0.0.5/24', family: 'IPv4', netmask: '', mac: '', internal: false },
    ],
  });
  assert.ok(own.check('2a02:1:2:301::99', 'ipv6'));
  assert.ok(own.check('2a02:1:2:3ff::1', 'ipv6'));
  assert.ok(!own.check('2a02:1:2:400::1', 'ipv6'));
  assert.ok(own.check('91.0.0.77', 'ipv4'));
  assert.ok(!own.check('91.0.1.1', 'ipv4'));
});

test('JSON-LD-Blöcke finden, auch in kaputten Seiten zügig', () => {
  const html = `İ<script>x</script><SCRIPT type='application/ld+json' id=a>{"a":1}</SCRIPT ><script type="application/ld+json">{`;
  assert.deepEqual(jsonLdBlocks(html), ['{"a":1}']);
  const start = Date.now();
  jsonLdBlocks('<script'.repeat(700_000));
  assert.ok(Date.now() - start < 2000);
});

test('Tags mit Bildern finden, auch in kaputten Seiten zügig', () => {
  const html = `<META property="og:image" content="/a.jpg"><meta name="description" content="geheim"><p>x</p>
    <img\nsrc=b.png><image src=c><img alt="A > B" src='d.png'><img src="data:${'A'.repeat(9000)}"><base href="/x/">`;
  assert.deepEqual(imageTags(html), ['<META property="og:image" content="/a.jpg">', '<img\nsrc=b.png>', `<img alt="A > B" src='d.png'>`, '<base href="/x/">']);
  const start = Date.now();
  imageTags('<img '.repeat(1_000_000));
  imageTags(`<img ${'a'.repeat(5_000_000)}`);
  imageTags('<img a="'.repeat(1_000_000));
  imageTags(`<img ${'='.repeat(1_000_000)}`);
  assert.ok(Date.now() - start < 2000);
});

describe('Abruf', () => {
  let port: number;
  const routes: Record<string, (req: IncomingMessage, res: ServerResponse) => void> = {
    '/rezept': (_, res) => {
      res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'content-encoding': 'gzip' });
      res.end(gzipSync('<html><script type="application/ld+json">{"name":"Käsespätzle"}</script>geheim</html>'));
    },
    '/bild': (_, res) => res.writeHead(200, { 'content-type': 'image/png' }).end('PNG'),
    '/shop/seite': (_, res) => res.writeHead(200, { 'content-type': 'text/html' }).end('<p>geheim</p><img src="a.jpg">'),
    '/kurz': (_, res) => res.writeHead(302, { location: '/shop/seite' }).end(),
    '/umweg': (_, res) => res.writeHead(302, { location: '/rezept' }).end(),
    '/kreis': (_, res) => res.writeHead(302, { location: '/kreis' }).end(),
    '/intern': (_, res) => res.writeHead(302, { location: `http://127.0.0.2:${port}/rezept` }).end(),
    '/datei': (_, res) => res.writeHead(302, { location: 'file:///etc/passwd' }).end(),
    '/bombe': (_, res) => {
      res.writeHead(200, { 'content-type': 'text/html', 'content-encoding': 'gzip' });
      res.end(gzipSync(Buffer.alloc(20 * 1024 * 1024)));
    },
  };
  const http = createServer((req, res) => {
    const route = routes[req.url ?? ''];
    if (route) route(req, res);
    else res.writeHead(404).end();
  });
  before(async () => {
    await new Promise<void>((r) => http.listen(0, '0.0.0.0', r));
    port = (http.address() as AddressInfo).port;
  });
  after(() => http.close());

  /** Erlaubt nur 127.0.0.1 und lässt damit 127.0.0.2 als „internes“ Ziel. */
  const local = () => new WebFetcher({ allowed: (ip) => ip === '127.0.0.1', ports: [String(port)] });
  const url = (path: string) => `http://127.0.0.1:${port}${path}`;

  test('liefert nur JSON-LD bzw. Bilder', async () => {
    assert.deepEqual(await local().recipe(url('/rezept')), { blocks: ['{"name":"Käsespätzle"}'] });
    assert.deepEqual(await local().recipe(url('/umweg')), { blocks: ['{"name":"Käsespätzle"}'] });
    assert.deepEqual(await local().image(url('/bild')), { data: Buffer.from('PNG').toString('base64') });
    await assert.rejects(local().image(url('/rezept')), /kein Bild/);
    await assert.rejects(local().recipe(url('/bild')), /kein Link/);
  });

  test('nennt die Bilder einer Seite, mit der Adresse nach Weiterleitungen', async () => {
    assert.deepEqual(await local().images(url('/kurz')), { url: url('/shop/seite'), blocks: [], tags: ['<img src="a.jpg">'] });
    const direct = await local().images(url('/bild'));
    assert.equal(direct.data, Buffer.from('PNG').toString('base64'));
    await assert.rejects(local().images(url('/intern')), /nicht erreichbar/);
  });

  test('lehnt interne Ziele, Umwege dorthin und Übergroßes ab', async () => {
    await assert.rejects(local().recipe(url('/intern')), /nicht erreichbar/);
    await assert.rejects(local().recipe(url('/datei')), /kein Link/);
    await assert.rejects(local().recipe(url('/kreis')), /nicht erreichbar/);
    await assert.rejects(local().recipe(url('/bombe')), /zu groß/);
    await assert.rejects(local().recipe(url('/fehlt')), /404/);
    // Ohne Ausnahmen für den Test: Adresse, Name und Port.
    const strict = new WebFetcher({ ports: [String(port)] });
    for (const host of ['127.0.0.1', 'localhost', '[::1]', '[::ffff:127.0.0.1]', '2130706433', '0x7f.1']) {
      await assert.rejects(strict.recipe(`http://${host}:${port}/rezept`), /nicht erreichbar/, host);
    }
    await assert.rejects(new WebFetcher({ allowed: () => true }).recipe(url('/rezept')), /nicht erreichbar/);
    await assert.rejects(local().recipe(`http://a:b@127.0.0.1:${port}/rezept`), /nicht erreichbar/);
    await assert.rejects(local().recipe('kein link'), /nicht erreichbar/);
  });
});
