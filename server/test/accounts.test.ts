import { request } from 'node:http';
import assert from 'node:assert/strict';
import { createHash, generateKeyPairSync, randomBytes, sign } from 'node:crypto';
import { after, before, describe, test } from 'node:test';
import WebSocket from 'ws';

import { FETCHES } from '../src/accounts.ts';
import { loadConfig } from '../src/config.ts';
import { databases } from './databases.ts';
import { ErrorCode, Op, encodeAccount, encodeHello, encodePresence, encodePush } from '../src/protocol.ts';
import { MemoryStore } from '../src/store.ts';
import type { Store } from '../src/store.ts';
import { SyncServer, vaultHash } from '../src/sync-server.ts';
import { currentStep, totpCode, totpStep } from '../src/totp.ts';

type Reply = Record<string, any>;

/** Schickt [frames] über eine Verbindung und liefert die Antworten bis zur letzten oder zum Fehler. */
class Conn {
  readonly frames: Buffer[] = [];
  readonly ws: WebSocket;
  private wake = () => {};

  private constructor(ws: WebSocket) {
    this.ws = ws;
    ws.on('message', (d) => {
      this.frames.push(d as Buffer);
      this.wake();
    });
  }

  static async open(port: number): Promise<Conn> {
    const ws = new WebSocket(`ws://localhost:${port}/sync`);
    const conn = new Conn(ws);
    await new Promise((res, rej) => ws.once('open', res).once('error', rej));
    return conn;
  }

  async next(): Promise<Buffer> {
    const deadline = Date.now() + 3000;
    while (this.frames.length === 0) {
      if (Date.now() > deadline) throw new Error('Zeitüberschreitung');
      await new Promise<void>((res) => {
        this.wake = res;
        setTimeout(res, 100);
      });
    }
    return this.frames.shift()!;
  }

  async account(request: Reply): Promise<Reply> {
    this.ws.send(encodeAccount(request));
    return parse(await this.next());
  }
}

function parse(f: Buffer): Reply {
  if (f[0] === Op.error) return { error: f[1] };
  if (f[0] === Op.accountOk) return JSON.parse(f.subarray(1).toString());
  return { frame: f[0] };
}

/** Passkey-Gerät in Software (ES256, ohne Attestierung). */
class Authenticator {
  private readonly origin: string;
  private readonly id = randomBytes(16);
  private readonly pair = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  private counter = 0;

  constructor(port: number) {
    this.origin = `http://localhost:${port}`;
  }

  private authData(rpId: string, credential = Buffer.alloc(0)): Buffer {
    const counter = Buffer.alloc(4);
    counter.writeUInt32BE(++this.counter);
    const flags = 0x05 | (credential.length ? 0x40 : 0); // Anwesenheit und Prüfung des Nutzers
    return Buffer.concat([createHash('sha256').update(rpId).digest(), Buffer.from([flags]), counter, credential]);
  }

  private wrap(response: Record<string, Buffer>): Reply {
    const id = this.id.toString('base64url');
    const fields = Object.entries(response).map(([k, v]) => [k, v.toString('base64url')]);
    return { id, rawId: id, type: 'public-key', clientExtensionResults: {}, response: Object.fromEntries(fields) };
  }

  create(options: Reply): Reply {
    const jwk = this.pair.publicKey.export({ format: 'jwk' });
    const cose = Buffer.concat([
      Buffer.from('a5010203262001215820', 'hex'),
      Buffer.from(jwk.x!, 'base64url'),
      Buffer.from('225820', 'hex'),
      Buffer.from(jwk.y!, 'base64url'),
    ]);
    const credential = Buffer.concat([Buffer.alloc(16), Buffer.from([0, 16]), this.id, cose]);
    const authData = this.authData(options['rp'].id, credential);
    const attestationObject = Buffer.concat([
      Buffer.from('a3', 'hex'),
      Buffer.from('63666d74646e6f6e65', 'hex'), // "fmt": "none"
      Buffer.from('6761747453746d74a0', 'hex'), // "attStmt": {}
      Buffer.from('68617574684461746158', 'hex'), // "authData": bytes
      Buffer.from([authData.length]),
      authData,
    ]);
    return this.wrap({ clientDataJSON: this.clientData('create', options, this.origin), attestationObject });
  }

  get(options: Reply, origin = this.origin): Reply {
    const clientDataJSON = this.clientData('get', options, origin);
    const authenticatorData = this.authData(options['rpId']);
    const signed = Buffer.concat([authenticatorData, createHash('sha256').update(clientDataJSON).digest()]);
    return this.wrap({ clientDataJSON, authenticatorData, signature: sign('sha256', signed, this.pair.privateKey) });
  }

  private clientData(type: string, options: Reply, origin: string): Buffer {
    return Buffer.from(JSON.stringify({ type: `webauthn.${type}`, challenge: options['challenge'], origin }));
  }
}

const b64 = (n: number) => randomBytes(n).toString('base64');
let nr = 0;
const newUser = () => `user${process.pid}.${Date.now()}.${nr++}`;

function suite(name: string, makeStore: () => Promise<Store>) {
  describe(name, () => {
    let store: Store;
    let server: SyncServer;
    let port: number;
    const config = { ...loadConfig({ ANDROID_FINGERPRINTS: Array(32).fill('AB').join(':') }), connectsPerIpPerMinute: 0 };

    before(async () => {
      store = await makeStore();
      server = new SyncServer(config, store);
      port = await server.listen(0, 'localhost');
    });
    after(async () => {
      await server.close();
      await store.close();
    });

    /** Einzelner Befehl, mit [token] angemeldet. */
    async function call(request: Reply, token?: string): Promise<Reply> {
      const c = await Conn.open(port);
      try {
        if (token) {
          const s = await c.account({ op: 'session', token });
          if (s['error']) return s;
        }
        return await c.account(request);
      } finally {
        c.ws.close();
      }
    }

    /** Verbindet wie die App: Anmeldung und HELLO, ohne die Antwort abzuwarten. */
    async function sync(vault: string, token?: string): Promise<{ conn: Conn; reply: Reply }> {
      const conn = await Conn.open(port);
      if (token) conn.ws.send(encodeAccount({ op: 'session', token }));
      conn.ws.send(encodeHello(Buffer.from(vault, 'base64'), 0));
      let reply = parse(await conn.next());
      if (reply['id']) reply = parse(await conn.next());
      return { conn, reply };
    }

    async function family() {
      const user = newUser();
      const auth = b64(32);
      const vault = b64(16);
      const r = await call({ op: 'register', user, auth, vault, box: 'QUFB' });
      return { user, auth, vault, id: r['id'] as string, token: r['token'] as string };
    }

    async function join(f: { vault: string; token: string }, role = 'parent') {
      const invite = b64(16);
      await call({ op: 'invite', invite, role, box: 'SU5W' }, f.token);
      const user = newUser();
      const auth = b64(32);
      const r = await call({ op: 'register', user, auth, vault: f.vault, box: 'QkJC', invite });
      return { user, auth, vault: f.vault, invite, id: r['id'] as string, token: r['token'] as string };
    }

    test('Webseiten abrufen nur mit Konto, begrenzt und nicht im internen Netz', async () => {
      const req = { op: 'fetch-recipe', url: 'http://127.0.0.1/' };
      assert.equal((await call(req))['error'], ErrorCode.sessionInvalid);
      const { token } = await family();
      assert.equal((await call(req, token))['error'], ErrorCode.fetchFailed);
      let last: Reply = {};
      for (let i = 0; i <= FETCHES && last['error'] !== ErrorCode.rateLimited; i++) last = await call(req, token);
      assert.equal(last['error'], ErrorCode.rateLimited);
    });

    test('Familie gründen, einladen, anmelden', async () => {
      const a = await family();
      assert.ok(a.token);
      assert.equal((await sync(a.vault, a.token)).reply['frame'], Op.synced);
      // Der Sync-Code allein genügt nicht mehr.
      assert.equal((await sync(a.vault)).reply['error'], ErrorCode.sessionInvalid);
      assert.equal((await sync(a.vault, b64(32))).reply['error'], ErrorCode.sessionInvalid);
      // Ein fremdes Konto auch nicht.
      const other = await family();
      assert.equal((await sync(a.vault, other.token)).reply['error'], ErrorCode.sessionInvalid);

      const invite = b64(16);
      assert.equal((await call({ op: 'invite', invite, role: 'child', box: 'SU5W' }))['error'], ErrorCode.sessionInvalid);
      await call({ op: 'invite', invite, role: 'child', box: 'SU5W' }, a.token);
      assert.deepEqual(await call({ op: 'invitation', invite }), { box: 'SU5W', role: 'child' });
      // Ein vergebener Name verbraucht die Einladung nicht.
      const join = { op: 'register', auth: b64(32), vault: a.vault, box: 'QkJC', invite };
      assert.equal((await call({ ...join, user: a.user }))['error'], ErrorCode.userTaken);
      // Die Einladung gilt nur für ihre Familie.
      assert.equal((await call({ ...join, user: newUser(), vault: b64(16) }))['error'], ErrorCode.inviteInvalid);
      const b = await call({ ...join, user: newUser() });
      assert.equal(b['role'], 'child');
      assert.equal((await sync(a.vault, b['token'])).reply['frame'], Op.synced);
      assert.equal((await call({ ...join, user: newUser() }))['error'], ErrorCode.inviteInvalid);
      assert.equal((await call({ op: 'invitation', invite }))['error'], ErrorCode.inviteInvalid);

      const { members } = await call({ op: 'members' }, b['token']);
      assert.deepEqual(
        members.map((m: Reply) => [m['id'], m['role']]),
        [
          [a.id, 'parent'],
          [b['id'], 'child'],
        ],
      );

      const login = await call({ op: 'login', user: a.user, auth: a.auth });
      assert.equal(login['box'], 'QUFB');
      assert.equal((await sync(a.vault, login['token'])).reply['frame'], Op.synced);
      await call({ op: 'logout', token: login['token'] });
      assert.equal((await sync(a.vault, login['token'])).reply['error'], ErrorCode.sessionInvalid);
      assert.equal((await sync(a.vault, a.token)).reply['frame'], Op.synced);
    });

    test('Wer die App offen hat, erfahren alle, die sie auch offen haben', async () => {
      const a = await family();
      const b = await join(a, 'child');
      const other = await family();
      const present = async (c: Conn) => {
        const f = await c.next();
        assert.equal(f[0], Op.present);
        return JSON.parse(f.subarray(1).toString());
      };
      assert.equal((await call({ op: 'session', token: a.token }))['presence'], true);

      const { conn: phone } = await sync(a.vault, a.token);
      phone.ws.send(encodePresence(true));
      assert.deepEqual(await present(phone), [a.id]);
      const { conn: kid } = await sync(a.vault, b.token);
      const { conn: stranger } = await sync(other.vault, other.token);
      stranger.ws.send(encodePresence(true));
      assert.deepEqual(await present(stranger), [other.id]);
      kid.ws.send(encodePresence(true));
      const both = [a.id, b.id].sort();
      assert.deepEqual(await present(kid), both);
      assert.deepEqual(await present(phone), both);

      // Ein zweites Gerät desselben Kontos ändert für die anderen nichts.
      const { conn: tablet } = await sync(a.vault, a.token);
      tablet.ws.send(encodePresence(true));
      assert.deepEqual(await present(tablet), both);
      phone.ws.send(encodePresence(false));
      tablet.ws.close();
      assert.deepEqual(await present(kid), [b.id]);
      // Im Hintergrund erfährt ein Gerät nichts mehr.
      kid.ws.send(encodePresence(false));
      assert.deepEqual(await phone.account({ op: 'session', token: a.token }), {
        id: a.id,
        role: 'parent',
        presence: true,
      });
      assert.equal(stranger.frames.length, 0);

      // Schon vor dem Ende des Nachholens gemeldet, aber ein fremdes Konto: niemand erfährt davon.
      phone.ws.send(encodePresence(true));
      assert.deepEqual(await present(phone), [a.id]);
      const intruder = await Conn.open(port);
      intruder.ws.send(encodeAccount({ op: 'session', token: other.token }));
      intruder.ws.send(encodeHello(Buffer.from(a.vault, 'base64'), 0));
      intruder.ws.send(encodePresence(true));
      assert.equal(parse(await intruder.next())['id'], other.id);
      assert.equal(parse(await intruder.next())['error'], ErrorCode.sessionInvalid);
      assert.equal(phone.frames.length, 0);
      for (const c of [phone, kid, stranger]) c.ws.close();
    });

    test('NEW_FAMILIES=off: keine neuen Familien, bestehende gehen weiter', async () => {
      const a = await family();
      const old = b64(16); // Sync von vor den Konten, mit Daten
      const { conn } = await sync(old);
      conn.ws.send(encodePush(1, [{ key: randomBytes(16), data: randomBytes(40) }]));
      assert.equal(parse(await conn.next())['frame'], Op.ack);
      conn.ws.close();
      config.newFamilies = false;
      try {
        const register = { op: 'register', auth: b64(32), box: 'QUFB' };
        const vault = b64(16);
        assert.equal((await call({ ...register, user: newUser(), vault }))['error'], ErrorCode.forbidden);
        // Auch nicht ohne Konto oder mit erfundener Einladung.
        assert.equal((await sync(vault)).reply['error'], ErrorCode.forbidden);
        const fake = { ...register, user: newUser(), vault, invite: b64(16) };
        assert.equal((await call(fake))['error'], ErrorCode.inviteInvalid);
        assert.equal((await sync(vault)).reply['error'], ErrorCode.forbidden);
        assert.equal((await call({ ...register, user: newUser(), vault }))['error'], ErrorCode.forbidden);

        // Die Familie von oben hat noch nichts hochgeladen und kommt trotzdem herein.
        assert.equal((await sync(a.vault, a.token)).reply['frame'], Op.synced);
        assert.ok((await call({ op: 'login', user: a.user, auth: a.auth }))['token']);
        const b = await join(a);
        assert.equal((await sync(b.vault, b.token)).reply['frame'], Op.synced);
        assert.ok((await call({ ...register, user: newUser(), vault: old }))['token']);

        // Persönliche Bereiche sind keine neuen Familien.
        const own = b64(16);
        await call({ op: 'personal', vault: own, box: 'UEVS' }, b.token);
        assert.equal((await sync(own, b.token)).reply['frame'], Op.synced);

        // Eine gelöschte Familie lässt sich nicht wieder anlegen.
        await call({ op: 'remove', id: b.id }, a.token);
        await call({ op: 'remove', id: a.id }, a.token);
        assert.equal((await sync(a.vault)).reply['frame'], Op.vaultDeleted);
        assert.equal((await call({ ...register, user: newUser(), vault: a.vault }))['error'], ErrorCode.forbidden);
      } finally {
        config.newFamilies = true;
      }
    });

    test('ohne Einladung in keine bestehende Familie', async () => {
      const a = await family();
      const r = await call({ op: 'register', user: newUser(), auth: b64(32), vault: a.vault, box: 'QUFB' });
      assert.equal(r['error'], ErrorCode.forbidden);
    });

    test('Passwort ändern meldet alle anderen Geräte ab', async () => {
      const a = await family();
      const { conn } = await sync(a.vault, a.token);
      const newAuth = b64(32);
      const change = { op: 'password', newAuth, box: 'TkVV' };
      assert.equal((await call({ ...change, auth: b64(32) }, a.token))['error'], ErrorCode.loginFailed);
      const r = await call({ ...change, auth: a.auth }, a.token);
      assert.equal(parse(await conn.next())['error'], ErrorCode.sessionInvalid);
      assert.equal((await sync(a.vault, a.token)).reply['error'], ErrorCode.sessionInvalid);
      assert.equal((await sync(a.vault, r['token'])).reply['frame'], Op.synced);
      assert.equal((await call({ op: 'login', user: a.user, auth: a.auth }))['error'], ErrorCode.loginFailed);
      assert.equal((await call({ op: 'login', user: a.user, auth: newAuth }))['box'], 'TkVV');
    });

    test('Entfernte Mitglieder verlieren sofort den Zugang', async () => {
      const a = await family();
      const b = await join(a, 'child');
      const { conn } = await sync(b.vault, b.token);
      // Kinder verwalten keine Konten, auch nicht das eigene.
      for (const request of [
        { op: 'remove', id: a.id },
        { op: 'remove', id: b.id },
        { op: 'role', id: b.id, role: 'parent' },
        { op: 'invite', invite: b64(16), role: 'parent', box: 'SU5W' },
      ]) {
        assert.equal((await call(request, b.token))['error'], ErrorCode.forbidden);
      }
      // Konten anderer Familien sind nicht erreichbar.
      const other = await family();
      await call({ op: 'remove', id: other.id }, a.token);
      assert.equal((await sync(other.vault, other.token)).reply['frame'], Op.synced);

      await call({ op: 'remove', id: b.id }, a.token);
      assert.equal(parse(await conn.next())['error'], ErrorCode.sessionInvalid);
      assert.equal((await sync(b.vault, b.token)).reply['error'], ErrorCode.sessionInvalid);
      assert.equal((await call({ op: 'login', user: b.user, auth: b.auth }))['error'], ErrorCode.loginFailed);
    });

    test('Zugang für Home Assistant: Familie, auf Wunsch Eltern, nie Persönliches', async () => {
      const a = await family();
      const kid = await join(a, 'child');
      const parents = b64(16);
      const personal = b64(16);
      await call({ op: 'parents', vault: parents, box: 'RUxU' }, a.token);
      await call({ op: 'personal', vault: personal, box: 'UEVS' }, a.token);
      /** Verbindet mit einem Zugang wie Home Assistant. */
      const open = async (access: string, vault: string) => {
        const conn = await Conn.open(port);
        const r = await conn.account({ op: 'access', access });
        if (r['error']) return { conn, reply: r };
        conn.ws.send(encodeHello(Buffer.from(vault, 'base64'), 0));
        return { conn, reply: parse(await conn.next()) };
      };

      const all = { op: 'access-add', access: b64(16), parents: true, box: 'QUxM' };
      const some = { op: 'access-add', access: b64(16), parents: false, box: 'U09N' };
      assert.equal((await call(all))['error'], ErrorCode.sessionInvalid);
      assert.equal((await call(all, kid.token))['error'], ErrorCode.forbidden);
      assert.equal((await call({ op: 'accesses' }, kid.token))['error'], ErrorCode.forbidden);
      assert.deepEqual(await call(all, a.token), {});
      assert.deepEqual(await call(some, a.token), {});
      assert.equal((await call(some, a.token))['error'], ErrorCode.forbidden);
      assert.deepEqual(await call({ op: 'access', access: all.access }), { parents: true, box: 'QUxM' });
      const { accesses } = await call({ op: 'accesses' }, a.token);
      assert.deepEqual(accesses.map((x: Reply) => x['parents']), [true, false]);

      const { conn, reply } = await open(all.access, a.vault);
      assert.equal(reply['frame'], Op.synced);
      assert.equal((await open(all.access, parents)).reply['frame'], Op.synced);
      assert.equal((await open(all.access, personal)).reply['error'], ErrorCode.sessionInvalid);
      const second = await open(some.access, a.vault);
      assert.equal(second.reply['frame'], Op.synced);
      assert.equal((await open(some.access, parents)).reply['error'], ErrorCode.sessionInvalid);
      const other = await family();
      assert.equal((await open(all.access, other.vault)).reply['error'], ErrorCode.sessionInvalid);

      // Änderungen gehen in beide Richtungen, verwalten kann der Zugang nichts.
      conn.ws.send(encodePush(1, [{ key: randomBytes(16), data: randomBytes(40) }]));
      assert.equal(parse(await conn.next())['frame'], Op.ack);
      assert.equal(parse(await second.conn.next())['frame'], Op.changes);
      assert.equal((await conn.account({ op: 'members' }))['error'], ErrorCode.sessionInvalid);

      // Andere Familien können ihn nicht zurückziehen, die eigene sofort.
      const id = accesses[1]['id'];
      await call({ op: 'access-remove', id }, other.token);
      assert.equal((await open(some.access, a.vault)).reply['frame'], Op.changes);
      await call({ op: 'access-remove', id }, a.token);
      assert.equal(parse(await second.conn.next())['error'], ErrorCode.sessionInvalid);
      assert.equal((await open(some.access, a.vault)).reply['error'], ErrorCode.sessionInvalid);

      // Er gibt sich auch selbst zurück.
      const own = await Conn.open(port);
      await own.account({ op: 'access', access: all.access });
      assert.deepEqual(await own.account({ op: 'access-remove' }), {});
      assert.deepEqual(await call({ op: 'accesses' }, a.token), { accesses: [] });

      // Wer kein Elternteil mehr ist, verliert die selbst eingerichteten.
      for (const change of [{ op: 'role', role: 'child' }, { op: 'remove' }]) {
        const b = await join(a, 'parent');
        const mine = { ...all, access: b64(16) };
        const theirs = { ...all, access: b64(16) };
        await call(mine, a.token);
        await call(theirs, b.token);
        const { conn: open2 } = await open(theirs.access, parents);
        await call({ ...change, id: b.id }, a.token);
        assert.equal(parse(await open2.next())['error'], ErrorCode.sessionInvalid);
        assert.equal((await call({ op: 'access', access: theirs.access }))['error'], ErrorCode.sessionInvalid);
        const left = (await call({ op: 'accesses' }, a.token))['accesses'];
        assert.deepEqual(left.map((x: Reply) => x['creator']), [a.id]);
        await call({ op: 'access-remove', id: left[0]['id'] }, a.token);
      }

      // Mit der Familie verschwinden ihre Zugänge.
      const last = { ...all, access: b64(16) };
      await call(last, other.token);
      await call({ op: 'remove', id: other.id }, other.token);
      assert.equal((await call({ op: 'access', access: last.access }))['error'], ErrorCode.sessionInvalid);
    });

    test('Ein Elternteil muss bleiben, mit dem letzten Konto gehen die Daten', async () => {
      const a = await family();
      const b = await join(a, 'child');
      await call({ op: 'invite', invite: b64(16), role: 'child', box: 'SU5W' }, a.token);
      assert.equal((await call({ op: 'remove', id: a.id }, a.token))['error'], ErrorCode.forbidden);
      assert.equal((await call({ op: 'role', id: a.id, role: 'child' }, a.token))['error'], ErrorCode.forbidden);
      await call({ op: 'role', id: b.id, role: 'parent' }, a.token);
      assert.deepEqual(await call({ op: 'remove', id: a.id }, a.token), {});
      const { members } = await call({ op: 'members' }, b.token);
      assert.deepEqual(members, [{ id: b.id, user: b.user, role: 'parent' }]);

      const { conn } = await sync(b.vault, b.token);
      conn.ws.send(encodePush(1, [{ key: Buffer.alloc(16, 1), data: Buffer.from('x') }]));
      assert.equal((await conn.next())[0], Op.ack);
      conn.ws.send(Buffer.from([Op.deleteVault]));
      assert.equal(parse(await conn.next())['error'], ErrorCode.forbidden);
      const { conn: again } = await sync(b.vault, b.token);
      assert.equal((await again.next())[0], Op.synced);
      await call({ op: 'remove', id: b.id }, b.token);
      assert.equal((await again.next())[0], Op.vaultDeleted);
      assert.equal((await sync(b.vault)).reply['frame'], Op.vaultDeleted);
    });

    test('Persönlicher Bereich: nur für das eigene Konto', async () => {
      const a = await family();
      const b = await join(a);
      const vault = b64(16);
      const create = { op: 'personal', vault, box: 'UEVS' };
      assert.equal((await call(create))['error'], ErrorCode.sessionInvalid);
      // Den Vault der Familie oder eines anderen Kontos bekommt niemand.
      assert.equal((await call({ ...create, vault: a.vault }, a.token))['error'], ErrorCode.forbidden);
      assert.deepEqual(await call(create, a.token), { box: 'UEVS' });
      assert.equal((await call({ ...create, box: 'QkJC' }, b.token))['error'], ErrorCode.forbidden);
      // Ein zweites Gerät bekommt den Schlüssel des ersten.
      assert.deepEqual(await call({ ...create, vault: b64(16), box: 'QkJC' }, a.token), { box: 'UEVS' });

      const before = await store.vaultCount();
      const { conn, reply } = await sync(vault, a.token);
      assert.equal(reply['frame'], Op.synced);
      conn.ws.send(encodePush(1, [{ key: Buffer.alloc(16, 1), data: Buffer.from('geheim') }]));
      assert.equal((await conn.next())[0], Op.ack);
      assert.equal(await store.vaultCount(), before);
      // Er wird keine neue Familie.
      const found = await call({ op: 'register', user: newUser(), auth: b64(32), vault, box: 'QUFB' });
      assert.equal(found['error'], ErrorCode.forbidden);
      // Er läuft nicht ab, solange es das Konto gibt.
      const own = vaultHash(Buffer.from(vault, 'base64'));
      await new Promise((r) => setTimeout(r, 1100));
      await store.expire(new Date(Date.now() + 5000), (v) => !v.equals(own));
      assert.equal((await store.head(own)).seq, 1);
      assert.equal((await sync(vault, b.token)).reply['error'], ErrorCode.sessionInvalid);
      assert.equal((await sync(vault)).reply['error'], ErrorCode.sessionInvalid);
      // Auch in der Familie taucht nichts davon auf.
      assert.equal((await sync(a.vault, b.token)).reply['frame'], Op.synced);

      // Passwort ändern meldet auch hier ab, die Daten bleiben erreichbar.
      const r = await call({ op: 'password', auth: a.auth, newAuth: b64(32), box: 'TkVV' }, a.token);
      assert.equal(parse(await conn.next())['error'], ErrorCode.sessionInvalid);
      assert.deepEqual(await call(create, r['token']), { box: 'UEVS' });
      assert.equal((await sync(vault, r['token'])).reply['frame'], Op.changes);

      // Mit dem Konto verschwinden die Daten.
      await call({ op: 'remove', id: a.id }, b.token);
      assert.equal((await store.head(vaultHash(Buffer.from(vault, 'base64')))).deleted, true);
    });

    test('Bereich der Eltern: für alle Elternteile, nie für Kinder', async () => {
      const a = await family();
      const b = await join(a);
      const kid = await join(a, 'child');
      const vault = b64(16);
      const create = { op: 'parents', vault, box: 'UEVS' };
      assert.equal((await call(create, kid.token))['error'], ErrorCode.forbidden);
      assert.deepEqual(await call(create, a.token), { box: 'UEVS' });
      assert.deepEqual(await call({ ...create, vault: b64(16), box: 'QkJC' }, b.token), { box: 'UEVS' });
      assert.equal((await call(create, kid.token))['error'], ErrorCode.forbidden);
      // Weder ein persönlicher Bereich noch eine neue oder andere Familie.
      const other = await family();
      for (const [request, token] of [
        [{ ...create, op: 'personal' }, kid.token],
        [create, other.token],
        [{ op: 'register', user: newUser(), auth: b64(32), vault, box: 'QUFB' }, undefined],
      ] as const) {
        assert.equal((await call(request, token))['error'], ErrorCode.forbidden);
      }

      const { conn } = await sync(vault, a.token);
      const live = await sync(vault, b.token);
      assert.equal(live.reply['frame'], Op.synced);
      conn.ws.send(encodePush(1, [{ key: Buffer.alloc(16, 1), data: Buffer.from('geheim') }]));
      assert.equal((await live.conn.next())[0], Op.changes);
      assert.equal((await sync(vault, kid.token)).reply['error'], ErrorCode.forbidden);
      assert.equal((await sync(vault, other.token)).reply['error'], ErrorCode.sessionInvalid);
      assert.equal((await sync(vault)).reply['error'], ErrorCode.sessionInvalid);

      // Löschen geht nur zusammen mit der Familie.
      const vandal = await sync(vault, a.token);
      assert.equal((await vandal.conn.next())[0], Op.synced);
      vandal.conn.ws.send(Buffer.from([Op.deleteVault]));
      assert.equal(parse(await vandal.conn.next())['error'], ErrorCode.forbidden);
      assert.equal((await store.head(vaultHash(Buffer.from(vault, 'base64')))).deleted, false);

      // Wer Kind wird, verliert den Zugang sofort, bleibt aber angemeldet.
      await call({ op: 'role', id: b.id, role: 'child' }, a.token);
      assert.equal(parse(await live.conn.next())['error'], ErrorCode.forbidden);
      assert.equal((await sync(vault, b.token)).reply['error'], ErrorCode.forbidden);
      assert.equal((await sync(a.vault, b.token)).reply['frame'], Op.synced);
      await call({ op: 'role', id: kid.id, role: 'parent' }, a.token);
      assert.equal((await sync(vault, kid.token)).reply['frame'], Op.changes);

      // Geht ein Elternteil, bleiben die Daten, mit der Familie verschwinden sie.
      const hash = vaultHash(Buffer.from(vault, 'base64'));
      await call({ op: 'remove', id: b.id }, a.token);
      await call({ op: 'remove', id: kid.id }, a.token);
      assert.equal((await store.head(hash)).deleted, false);
      await call({ op: 'remove', id: a.id }, a.token);
      assert.equal((await store.head(hash)).deleted, true);
    });

    test('Passwort raten wird gebremst, ungültige Befehle werden abgewiesen', async () => {
      const a = await family();
      const codes = [];
      for (let i = 0; i < 11; i++) codes.push((await call({ op: 'login', user: a.user, auth: b64(32) }))['error']);
      assert.deepEqual(codes, [...Array(10).fill(ErrorCode.loginFailed), ErrorCode.rateLimited]);
      assert.equal((await call({ op: 'login', user: a.user, auth: a.auth }))['error'], ErrorCode.rateLimited);
      for (const bad of [
        { op: 'gibtsnicht' },
        { op: 'login', user: 'Groß Schreibung', auth: b64(32) },
        { op: 'login', user: 'anna', auth: b64(31) },
        { op: 'register', user: newUser(), auth: b64(32), vault: b64(16), box: '<script>' },
      ]) {
        assert.equal((await call(bad))['error'], ErrorCode.badRequest);
      }
    });

    test('Zweiter Faktor: TOTP und Wiederherstellungscodes, jeder nur einmal', async () => {
      const a = await family();
      const secret = randomBytes(20);
      // Fest: Beginnt mitten im Test der nächste Zeitschritt, wäre `code()` sonst ein neuer, noch gültiger Code.
      const step = currentStep();
      const code = (offset = 0) => totpCode(secret, step + offset);
      const enable = { op: 'totp-enable', secret: secret.toString('base64') };
      assert.equal((await call({ ...enable, auth: b64(32), code: code() }, a.token))['error'], ErrorCode.loginFailed);
      assert.equal((await call({ ...enable, auth: a.auth, code: code(5) }, a.token))['error'], ErrorCode.codeInvalid);
      const { recovery } = await call({ ...enable, auth: a.auth, code: code() }, a.token);
      assert.equal(recovery.length, 8);

      const login = { op: 'login', user: a.user, auth: a.auth };
      assert.equal((await call(login))['error'], ErrorCode.totpRequired);
      assert.equal((await call({ ...login, auth: b64(32) }))['error'], ErrorCode.loginFailed);
      // Der Code von der Einrichtung ist verbraucht, der nächste geht einmal.
      assert.equal((await call({ ...login, code: code() }))['error'], ErrorCode.codeInvalid);
      const next = code(1);
      const both = await Promise.all([call({ ...login, code: next }), call({ ...login, code: next })]);
      assert.equal(both.filter((r) => r['token']).length, 1);

      const saved = recovery[3].toUpperCase().replace('-', ' ');
      assert.ok((await call({ ...login, code: saved }))['token']);
      assert.equal((await call({ ...login, code: saved }))['error'], ErrorCode.codeInvalid);
      assert.deepEqual(await call({ op: 'security' }, a.token), { totp: true, recovery: 7, passkeys: [] });

      assert.equal((await call({ op: 'totp-disable', auth: b64(32) }, a.token))['error'], ErrorCode.loginFailed);
      await call({ op: 'totp-disable', auth: a.auth }, a.token);
      assert.ok((await call(login))['token']);
    });

    test('Passkey hinzufügen, damit anmelden, entfernen', async () => {
      const a = await family();
      const key = new Authenticator(port);
      const options = await call({ op: 'passkey-options' }, a.token);
      assert.equal(options['rp'].id, 'localhost');
      const add = { op: 'passkey-add', auth: a.auth, name: 'Handy', box: 'S0VZ' };
      const response = key.create(options);
      // Die Challenge gilt nur für das eigene Konto und nur einmal.
      const other = await family();
      const stolen = await call({ ...add, auth: other.auth, response }, other.token);
      assert.equal(stolen['error'], ErrorCode.passkeyInvalid);
      assert.equal((await call({ ...add, response }, a.token))['error'], ErrorCode.passkeyInvalid);
      const again = key.create(await call({ op: 'passkey-options' }, a.token));
      assert.deepEqual(await call({ ...add, response: again }, a.token), {});

      const login = async (origin?: string) =>
        call({ op: 'passkey-login', response: key.get(await call({ op: 'passkey-login-options' }), origin) });
      const r = await login();
      assert.deepEqual([r['user'], r['role'], r['box']], [a.user, 'parent', 'S0VZ']);
      assert.equal((await sync(a.vault, r['token'])).reply['frame'], Op.synced);
      assert.equal((await login('https://localhost.example.org'))['error'], ErrorCode.passkeyInvalid);
      assert.equal((await login('http://example.org'))['error'], ErrorCode.passkeyInvalid);
      assert.ok((await login('android:apk-key-hash:' + Buffer.alloc(32, 0xab).toString('base64url')))['token']);
      const old = key.get(await call({ op: 'passkey-login-options' }));
      assert.ok((await call({ op: 'passkey-login', response: old }))['token']);
      assert.equal((await call({ op: 'passkey-login', response: old }))['error'], ErrorCode.passkeyInvalid);

      const { passkeys } = await call({ op: 'security' }, a.token);
      assert.deepEqual(passkeys.map((k: Reply) => k['name']), ['Handy']);
      await call({ op: 'passkey-remove', id: passkeys[0].id }, other.token);
      assert.ok((await login())['token']);
      await call({ op: 'passkey-remove', id: passkeys[0].id }, a.token);
      assert.equal((await login())['error'], ErrorCode.passkeyInvalid);
    });

    test('Listen per Link freigeben: ansehen ohne Konto, ändern nur in der Familie', async () => {
      const a = await family();
      await sync(a.vault, a.token);
      const id = randomBytes(16);
      const view = (headers = {}) => fetch(`http://localhost:${port}/share/${id.toString('hex')}`, { headers });
      const put = { op: 'share-put', vault: a.vault, id: id.toString('base64'), rev: b64(16), box: b64(200_000) };
      assert.equal((await view()).status, 404);
      assert.equal((await call(put))['error'], ErrorCode.sessionInvalid);
      const kid = await join(a, 'child');
      assert.equal((await call(put, kid.token))['error'], ErrorCode.forbidden);
      assert.deepEqual(await call(put, a.token), {});

      const seen = await view();
      assert.deepEqual(await seen.json(), { box: put.box, checks: [] });
      assert.equal((await view({ 'if-none-match': seen.headers.get('etag')! })).status, 304);

      // Auch ein Kinderkonto hält die Freigabe aktuell.
      const next = { ...put, rev: b64(16), box: b64(100) };
      assert.deepEqual(await call(next, kid.token), {});
      const newer = await view({ 'if-none-match': seen.headers.get('etag')! });
      assert.equal(((await newer.json()) as Reply)['box'], next.box);
      const list = { op: 'shares', vault: a.vault };
      const hash = createHash('sha256').update(id).digest('base64');
      assert.deepEqual(await call(list, kid.token), { shares: [{ id: hash, rev: next.rev, check: false, checks: [] }] });

      // Andere Familien kommen nicht heran, auch nicht über ihren eigenen Vault.
      const other = await family();
      await sync(other.vault, other.token);
      const remove = { op: 'share-remove', vault: a.vault, id: hash };
      for (const req of [list, put, remove]) {
        assert.equal((await call(req, other.token))['error'], ErrorCode.forbidden);
      }
      assert.equal((await call({ ...put, vault: other.vault }, other.token))['error'], ErrorCode.forbidden);
      await call({ ...remove, vault: other.vault }, other.token);
      assert.equal((await view()).status, 200);

      assert.equal((await call({ ...put, box: 'A'.repeat(350_004) }, a.token))['error'], ErrorCode.tooLarge);
      assert.equal((await call({ ...put, box: '<b>' }, a.token))['error'], ErrorCode.badRequest);
      await call(remove, a.token);
      assert.equal((await view()).status, 404);

      // Mit der Familie verschwinden auch ihre Freigaben.
      await call(put, a.token);
      await call({ op: 'remove', id: kid.id }, a.token);
      await call({ op: 'remove', id: a.id }, a.token);
      assert.equal((await view()).status, 404);
    });

    test('Abhaken über den Link: nur wenn erlaubt, Geräte erfahren es sofort', async () => {
      const a = await family();
      const { conn } = await sync(a.vault, a.token);
      const kid = await join(a, 'child');
      const id = randomBytes(16);
      const link = `http://localhost:${port}/share/${id.toString('hex')}`;
      const check = async (body: string) => (await fetch(link, { method: 'POST', body })).status;
      const put = { op: 'share-put', vault: a.vault, id: id.toString('base64'), rev: b64(16), box: b64(50) };
      assert.equal(await check('QUFB'), 404);
      await call(put, a.token);
      assert.equal(await check('QUFB'), 403);
      // Kinderkonten halten nur den Inhalt aktuell.
      await call({ ...put, check: true }, kid.token);
      assert.equal(await check('QUFB'), 403);
      await call({ ...put, check: true }, a.token);
      await call(put, kid.token);
      const etag = (await fetch(link)).headers.get('etag')!;
      assert.equal(await check('QUFB'), 200);
      assert.equal(parse(await conn.next())['frame'], Op.shareChecked);
      assert.equal(await check('QkJC'), 200);
      assert.equal(await check('A'.repeat(1004)), 400);
      assert.equal(await check('{}'), 400);
      const seen = (await (await fetch(link, { headers: { 'if-none-match': etag } })).json()) as Reply;
      assert.deepEqual(seen['checks'], ['QUFB', 'QkJC']);

      const overview = async () => (await call({ op: 'shares', vault: a.vault }, kid.token))['shares'][0].checks;
      const [first, second] = await overview();
      assert.ok(second.at > first.at);
      const seen0 = (await call({ op: 'shares', vault: a.vault }, a.token))['shares'][0];
      assert.ok(Math.abs(Date.now() - first.at) < 5000);
      // Mit der neuen Kopie verschwindet nur, was darin steckt.
      await call({ ...put, rev: b64(16), applied: [first.nr] }, kid.token);
      assert.deepEqual(await overview(), [second]);
      // Auch ohne neue Kopie umstellbar, aber nur von Eltern.
      const off = { op: 'share-check', vault: a.vault, id: seen0.id, check: false };
      assert.equal((await call(off, kid.token))['error'], ErrorCode.forbidden);
      assert.equal(await check('QUFB'), 200);
      await call(off, a.token);
      assert.equal(await check('QUFB'), 403);
      assert.equal((await call({ ...put, applied: ['x'] }, a.token))['error'], ErrorCode.badRequest);
      conn.ws.close();
    });

    test('Ungültige Adressen beenden den Server nicht', async () => {
      for (const method of ['GET', 'POST']) {
        const status = await new Promise((resolve, reject) => {
          request({ port, path: '//', method }, (res) => resolve(res.resume().statusCode)).on('error', reject).end();
        });
        assert.equal(status, 404);
      }
    });

    test('Freigaben persönlicher Listen gehören nur dem eigenen Konto', async () => {
      const a = await family();
      const b = await join(a);
      const vault = b64(16);
      await call({ op: 'personal', vault, box: 'UEVS' }, a.token);
      await sync(vault, a.token);
      const put = { op: 'share-put', vault, id: b64(16), rev: b64(16), box: b64(50) };
      assert.equal((await call(put, b.token))['error'], ErrorCode.forbidden);
      assert.deepEqual(await call(put, a.token), {});
      assert.equal((await call({ op: 'shares', vault }, b.token))['error'], ErrorCode.forbidden);
      for (let i = 1; i < 50; i++) assert.deepEqual(await call({ ...put, id: b64(16) }, a.token), {});
      assert.equal((await call({ ...put, id: b64(16) }, a.token))['error'], ErrorCode.quotaExceeded);
      assert.deepEqual(await call({ ...put, rev: b64(16) }, a.token), {});
    });

    test('Mit der Familie laufen auch ihre Konten ab', async () => {
      const a = await family();
      await new Promise((r) => setTimeout(r, 1100));
      await store.expire(new Date(Date.now() + 5000));
      assert.equal((await call({ op: 'login', user: a.user, auth: a.auth }))['error'], ErrorCode.loginFailed);
    });
  });
}

test('TOTP entspricht RFC 6238', () => {
  const secret = Buffer.from('12345678901234567890');
  assert.equal(totpCode(secret, currentStep(1111111109_000)), '081804');
  assert.equal(totpStep(secret, '287 082', 0, 59_000), 1);
  assert.equal(totpStep(secret, '287082', 1, 59_000), null);
  assert.equal(totpStep(secret, '287082', 0, 150_000), null);
});

suite('Konten im Arbeitsspeicher', async () => new MemoryStore());

for (const { name, open } of databases) suite(`Konten in ${name}`, open);
