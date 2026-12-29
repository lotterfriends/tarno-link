import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import type { Pool, PoolConnection, ResultSetHeader, RowDataPacket } from 'mysql2/promise';

import { TokenBucket } from './limits.ts';
import { PasskeyVerifier } from './passkeys.ts';
import type { Passkey, RelyingParty } from './passkeys.ts';
import { ErrorCode, ProtocolError } from './protocol.ts';
import { newRecoveryCodes, normalizeRecoveryCode, totpStep } from './totp.ts';

/** Elternteile verwalten die Konten der Familie, Kinder nicht. */
export type Role = 'parent' | 'child';

/**
 * Konten der Familienmitglieder.
 *
 * Das Passwort verlässt das Gerät nie: Die App leitet daraus per Argon2id zwei
 * Werte ab. `auth` weist das Konto beim Server aus, mit dem anderen ist `box`
 * verschlüsselt. In `box` steckt der Sync-Code der Familie, mit dem alle Daten
 * verschlüsselt sind. Der Server kann ihn also nicht lesen.
 *
 * Eine Einladung funktioniert genauso: Der Server kennt nur eine aus dem
 * Einladungscode abgeleitete ID und eine `box`, die sich nur mit dem Code
 * selbst öffnen lässt.
 *
 * Sobald eine Familie (ein Vault) Mitglieder hat, kommen nur noch deren Konten
 * an ihre Daten; der Sync-Code allein genügt dann nicht mehr.
 */
export interface Totp {
  secret: Buffer;
  /** Zuletzt verwendeter Zeitschritt: Jeder Code gilt nur einmal. */
  step: number;
  /** SHA-256 (hex) der unbenutzten Wiederherstellungscodes. */
  recovery: string[];
}

export interface Account {
  id: string;
  user: string;
  /** Gehashte Vault-ID der Familie (siehe `vaultHash`). */
  vault: Buffer;
  role: Role;
  /** SHA-256 von `auth`. */
  auth: Buffer;
  /** Verschlüsselter Sync-Code. */
  box: string;
  /** Zweiter Faktor, `null` = nur Passwort. */
  totp: Totp | null;
}

export interface Invite {
  id: Buffer;
  vault: Buffer;
  /** Rolle des Kontos, das damit entsteht. */
  role: Role;
  box: string;
  expiresAt: number;
}

export type CreateResult = 'ok' | 'userTaken' | 'inviteInvalid' | 'vaultTaken';

export interface AccountStore {
  byId(id: string): Promise<Account | null>;
  byUser(user: string): Promise<Account | null>;
  bySession(token: Buffer): Promise<Account | null>;
  /**
   * Legt ein Konto an. Mit [invite] tritt es der Familie der Einladung bei
   * (die Einladung ist danach verbraucht), sonst gründet es die Familie
   * `account.vault` als Elternteil. `account.role` wird gesetzt.
   */
  create(account: Account, invite: Buffer | null): Promise<CreateResult>;
  /** Neues Passwort; alle Sitzungen des Kontos enden. */
  setPassword(id: string, auth: Buffer, box: string): Promise<void>;
  /** In der Reihenfolge des Beitritts. */
  members(vault: Buffer): Promise<Account[]>;
  /**
   * Löscht das Konto samt Sitzungen und Passkeys und liefert die Zahl der
   * übrigen Mitglieder. Mit dem letzten Konto verfallen auch die Einladungen.
   * `null` und nichts gelöscht, wenn sonst nur Kinder übrig blieben.
   */
  remove(account: Account): Promise<number | null>;
  /** `false` und nichts geändert, wenn es sonst kein Elternteil mehr gäbe. */
  setRole(account: Account, role: Role): Promise<boolean>;
  setTotp(id: string, totp: Totp | null): Promise<void>;
  /**
   * Verbraucht einen Code: ersetzt den Stand nur, wenn er noch [before] ist.
   * `false`, wenn ihn inzwischen eine andere Anmeldung verbraucht hat.
   */
  useTotp(id: string, before: Totp, after: Totp): Promise<boolean>;
  addPasskey(passkey: Passkey): Promise<void>;
  passkey(id: string): Promise<Passkey | null>;
  passkeys(accountId: string): Promise<Passkey[]>;
  setPasskeyCounter(id: string, counter: number): Promise<void>;
  removePasskey(accountId: string, id: string): Promise<void>;
  addSession(accountId: string, token: Buffer): Promise<void>;
  removeSession(token: Buffer): Promise<void>;
  addInvite(invite: Invite): Promise<void>;
  /** `null`, wenn es sie nicht gibt oder sie abgelaufen ist. */
  invite(id: Buffer): Promise<Invite | null>;
}

// ---------------------------------------------------------------------------

export class MemoryAccounts implements AccountStore {
  private readonly accounts = new Map<string, Account>();
  private readonly sessions = new Map<string, string>();
  private readonly keys = new Map<string, Passkey>();
  private readonly invites = new Map<string, Invite>();
  private readonly touchVault: (vault: Buffer) => Promise<void>;

  /** [touchVault] legt den Vault an, falls er fehlt. */
  constructor(touchVault: (vault: Buffer) => Promise<void>) {
    this.touchVault = touchVault;
  }

  async byId(id: string) {
    return this.accounts.get(id) ?? null;
  }

  async byUser(user: string) {
    return [...this.accounts.values()].find((a) => a.user === user) ?? null;
  }

  async bySession(token: Buffer) {
    return this.accounts.get(this.sessions.get(token.toString('hex')) ?? '') ?? null;
  }

  async create(account: Account, inviteId: Buffer | null): Promise<CreateResult> {
    await this.touchVault(account.vault);
    if (await this.byUser(account.user)) return 'userTaken';
    account.role = 'parent';
    if (inviteId) {
      const invite = await this.invite(inviteId);
      if (!invite || !invite.vault.equals(account.vault)) return 'inviteInvalid';
      account.role = invite.role;
      this.invites.delete(inviteId.toString('hex'));
    } else if ((await this.members(account.vault)).length > 0) {
      return 'vaultTaken';
    }
    this.accounts.set(account.id, account);
    return 'ok';
  }

  async setPassword(id: string, auth: Buffer, box: string) {
    Object.assign(this.accounts.get(id)!, { auth, box });
    this.endSessions(id);
  }

  async members(vault: Buffer) {
    return [...this.accounts.values()].filter((a) => a.vault.equals(vault));
  }

  private async othersOf(account: Account) {
    return (await this.members(account.vault)).filter((a) => a.id !== account.id);
  }

  async remove(account: Account) {
    const rest = await this.othersOf(account);
    if (rest.length > 0 && !rest.some((a) => a.role === 'parent')) return null;
    this.drop(account.id);
    if (rest.length === 0) this.dropInvites(account.vault);
    return rest.length;
  }

  async setRole(account: Account, role: Role) {
    if (role === 'child' && !(await this.othersOf(account)).some((a) => a.role === 'parent')) return false;
    this.accounts.get(account.id)!.role = role;
    return true;
  }

  async setTotp(id: string, totp: Totp | null) {
    this.accounts.get(id)!.totp = totp;
  }

  async useTotp(id: string, before: Totp, after: Totp) {
    const a = this.accounts.get(id);
    if (a?.totp !== before) return false;
    a.totp = after;
    return true;
  }

  async addPasskey(passkey: Passkey) {
    this.keys.set(passkey.id, passkey);
  }

  async passkey(id: string) {
    return this.keys.get(id) ?? null;
  }

  async passkeys(accountId: string) {
    return [...this.keys.values()].filter((k) => k.account === accountId);
  }

  async setPasskeyCounter(id: string, counter: number) {
    this.keys.get(id)!.counter = counter;
  }

  async removePasskey(accountId: string, id: string) {
    if (this.keys.get(id)?.account === accountId) this.keys.delete(id);
  }

  private drop(id: string) {
    this.accounts.delete(id);
    this.endSessions(id);
    for (const [k, key] of this.keys) if (key.account === id) this.keys.delete(k);
  }

  private endSessions(id: string) {
    for (const [token, owner] of this.sessions) if (owner === id) this.sessions.delete(token);
  }

  async addSession(accountId: string, token: Buffer) {
    this.sessions.set(token.toString('hex'), accountId);
  }

  async removeSession(token: Buffer) {
    this.sessions.delete(token.toString('hex'));
  }

  async addInvite(invite: Invite) {
    this.invites.set(invite.id.toString('hex'), invite);
  }

  async invite(id: Buffer) {
    const i = this.invites.get(id.toString('hex'));
    return i && i.expiresAt > Date.now() ? i : null;
  }

  /** Alles, was zu [vault] gehört (beim Ablauf des Vaults). */
  async dropVault(vault: Buffer) {
    for (const a of await this.members(vault)) this.drop(a.id);
    this.dropInvites(vault);
  }

  private dropInvites(vault: Buffer) {
    for (const [k, i] of this.invites) if (i.vault.equals(vault)) this.invites.delete(k);
  }
}

// ---------------------------------------------------------------------------

export const ACCOUNT_SCHEMA = [
  `CREATE TABLE IF NOT EXISTS accounts (
     nr         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
     id         CHAR(16)        CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
     user       VARCHAR(64)     CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
     vault      BINARY(32)      NOT NULL,
     role       ENUM('parent', 'child') NOT NULL,
     auth       BINARY(32)      NOT NULL,
     box        VARCHAR(512)    CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
     totp       JSON            NULL,
     created_at TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
     PRIMARY KEY (nr),
     UNIQUE KEY by_id (id),
     UNIQUE KEY by_user (user),
     CONSTRAINT fk_accounts_vault FOREIGN KEY (vault) REFERENCES vaults (id) ON DELETE CASCADE
   ) ENGINE=InnoDB`,
  `CREATE TABLE IF NOT EXISTS sessions (
     token      BINARY(32)      NOT NULL,
     account    CHAR(16)        CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
     created_at TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
     PRIMARY KEY (token),
     CONSTRAINT fk_sessions_account FOREIGN KEY (account) REFERENCES accounts (id) ON DELETE CASCADE
   ) ENGINE=InnoDB`,
  `CREATE TABLE IF NOT EXISTS passkeys (
     nr         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
     id         VARCHAR(1400)   CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
     account    CHAR(16)        CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
     rp_id      VARCHAR(255)    CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
     name       VARCHAR(100)    CHARACTER SET utf8mb4 NOT NULL,
     public_key BLOB            NOT NULL,
     counter    BIGINT UNSIGNED NOT NULL,
     box        VARCHAR(512)    CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
     created_at BIGINT UNSIGNED NOT NULL,
     PRIMARY KEY (nr),
     UNIQUE KEY by_id (id),
     CONSTRAINT fk_passkeys_account FOREIGN KEY (account) REFERENCES accounts (id) ON DELETE CASCADE
   ) ENGINE=InnoDB`,
  `CREATE TABLE IF NOT EXISTS invites (
     id         BINARY(32)      NOT NULL,
     vault      BINARY(32)      NOT NULL,
     role       ENUM('parent', 'child') NOT NULL,
     box        VARCHAR(512)    CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
     expires_at BIGINT UNSIGNED NOT NULL,
     PRIMARY KEY (id),
     CONSTRAINT fk_invites_vault FOREIGN KEY (vault) REFERENCES vaults (id) ON DELETE CASCADE
   ) ENGINE=InnoDB`,
];

const SELECT = 'SELECT a.id, a.user, a.vault, a.role, a.auth, a.box, CAST(a.totp AS CHAR) AS totp FROM accounts a';

function totpToJson(t: Totp | null): string | null {
  return t && JSON.stringify({ secret: t.secret.toString('base64'), step: t.step, recovery: t.recovery });
}

function totpFromJson(json: string | null): Totp | null {
  if (!json) return null;
  const j = JSON.parse(json);
  return { secret: Buffer.from(j.secret, 'base64'), step: j.step, recovery: j.recovery };
}

function passkeyOf(r: RowDataPacket): Passkey {
  return {
    id: r['id'],
    account: r['account'],
    rpId: r['rp_id'],
    name: r['name'],
    publicKey: r['public_key'],
    counter: Number(r['counter']),
    box: r['box'],
    createdAt: Number(r['created_at']),
  };
}

function accountOf(row: RowDataPacket | undefined): Account | null {
  if (!row) return null;
  return {
    id: row['id'],
    user: row['user'],
    vault: row['vault'],
    role: row['role'],
    auth: row['auth'],
    box: row['box'],
    totp: totpFromJson(row['totp']),
  };
}

export class MySqlAccounts implements AccountStore {
  private readonly pool: Pool;
  private readonly touchVault: (vault: Buffer) => Promise<void>;

  /** [touchVault] legt den Vault an, falls er fehlt. */
  constructor(pool: Pool, touchVault: (vault: Buffer) => Promise<void>) {
    this.pool = pool;
    this.touchVault = touchVault;
  }

  private async one(where: string, value: unknown): Promise<Account | null> {
    const [rows] = await this.pool.query<RowDataPacket[]>(`${SELECT} ${where}`, [value]);
    return accountOf(rows[0]);
  }

  byId(id: string) {
    return this.one('WHERE a.id = ?', id);
  }

  byUser(user: string) {
    return this.one('WHERE a.user = ?', user);
  }

  bySession(token: Buffer) {
    return this.one('JOIN sessions s ON s.account = a.id WHERE s.token = ?', token);
  }

  /** Läuft, solange die Zeile des Vaults gesperrt ist: Änderungen an einer Familie nacheinander. */
  private async locked<T>(vault: Buffer, action: (conn: PoolConnection) => Promise<T>): Promise<T> {
    const conn = await this.pool.getConnection();
    try {
      await conn.beginTransaction();
      await conn.query('SELECT id FROM vaults WHERE id = ? FOR UPDATE', [vault]);
      const result = await action(conn);
      await conn.commit();
      return result;
    } catch (e) {
      await conn.rollback().catch(() => {});
      throw e;
    } finally {
      conn.release();
    }
  }

  async create(account: Account, inviteId: Buffer | null): Promise<CreateResult> {
    await this.touchVault(account.vault);
    try {
      return await this.locked(account.vault, async (conn) => {
        account.role = 'parent';
        if (inviteId) {
          const invite = await this.invite(inviteId, conn);
          if (!invite) return 'inviteInvalid';
          account.role = invite.role;
          const [used] = await conn.query<ResultSetHeader>(
            'DELETE FROM invites WHERE id = ? AND vault = ? AND expires_at > ?',
            [inviteId, account.vault, Date.now()],
          );
          if (used.affectedRows !== 1) return 'inviteInvalid';
        } else {
          const [rows] = await conn.query<RowDataPacket[]>('SELECT id FROM accounts WHERE vault = ? LIMIT 1', [
            account.vault,
          ]);
          if (rows.length) return 'vaultTaken';
        }
        await conn.query('INSERT INTO accounts (id, user, vault, role, auth, box) VALUES (?, ?, ?, ?, ?, ?)', [
          account.id,
          account.user,
          account.vault,
          account.role,
          account.auth,
          account.box,
        ]);
        return 'ok';
      });
    } catch (e) {
      // Zurückgerollt: Die Einladung gilt weiter.
      if ((e as { code?: string }).code === 'ER_DUP_ENTRY') return 'userTaken';
      throw e;
    }
  }

  async setPassword(id: string, auth: Buffer, box: string) {
    await this.pool.query('UPDATE accounts SET auth = ?, box = ? WHERE id = ?', [auth, box, id]);
    await this.pool.query('DELETE FROM sessions WHERE account = ?', [id]);
  }

  async members(vault: Buffer) {
    const [rows] = await this.pool.query<RowDataPacket[]>(`${SELECT} WHERE a.vault = ? ORDER BY a.nr`, [vault]);
    return rows.map((r) => accountOf(r)!);
  }

  private async others(conn: PoolConnection, account: Account): Promise<{ count: number; parents: number }> {
    const [rows] = await conn.query<RowDataPacket[]>(
      "SELECT COUNT(*) AS n, COALESCE(SUM(role = 'parent'), 0) AS p FROM accounts WHERE vault = ? AND id <> ?",
      [account.vault, account.id],
    );
    return { count: Number(rows[0]!['n']), parents: Number(rows[0]!['p']) };
  }

  remove(account: Account) {
    return this.locked(account.vault, async (conn) => {
      const rest = await this.others(conn, account);
      if (rest.count > 0 && rest.parents === 0) return null;
      await conn.query('DELETE FROM accounts WHERE id = ?', [account.id]);
      if (rest.count === 0) await conn.query('DELETE FROM invites WHERE vault = ?', [account.vault]);
      return rest.count;
    });
  }

  setRole(account: Account, role: Role) {
    return this.locked(account.vault, async (conn) => {
      if (role === 'child' && (await this.others(conn, account)).parents === 0) return false;
      await conn.query('UPDATE accounts SET role = ? WHERE id = ?', [role, account.id]);
      return true;
    });
  }

  async setTotp(id: string, totp: Totp | null) {
    await this.pool.query('UPDATE accounts SET totp = ? WHERE id = ?', [totpToJson(totp), id]);
  }

  async useTotp(id: string, before: Totp, after: Totp) {
    const [r] = await this.pool.query<ResultSetHeader>(
      'UPDATE accounts SET totp = ? WHERE id = ? AND totp = CAST(? AS JSON)',
      [totpToJson(after), id, totpToJson(before)],
    );
    return r.affectedRows === 1;
  }

  async addPasskey(k: Passkey) {
    await this.pool.query(
      'INSERT INTO passkeys (id, account, rp_id, name, public_key, counter, box, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [k.id, k.account, k.rpId, k.name, k.publicKey, k.counter, k.box, k.createdAt],
    );
  }

  async passkey(id: string) {
    const [rows] = await this.pool.query<RowDataPacket[]>('SELECT * FROM passkeys WHERE id = ?', [id]);
    return rows[0] ? passkeyOf(rows[0]) : null;
  }

  async passkeys(accountId: string) {
    const [rows] = await this.pool.query<RowDataPacket[]>('SELECT * FROM passkeys WHERE account = ? ORDER BY nr', [
      accountId,
    ]);
    return rows.map(passkeyOf);
  }

  async setPasskeyCounter(id: string, counter: number) {
    await this.pool.query('UPDATE passkeys SET counter = ? WHERE id = ?', [counter, id]);
  }

  async removePasskey(accountId: string, id: string) {
    await this.pool.query('DELETE FROM passkeys WHERE account = ? AND id = ?', [accountId, id]);
  }

  async addSession(accountId: string, token: Buffer) {
    await this.pool.query('INSERT INTO sessions (token, account) VALUES (?, ?)', [token, accountId]);
  }

  async removeSession(token: Buffer) {
    await this.pool.query('DELETE FROM sessions WHERE token = ?', [token]);
  }

  async addInvite(i: Invite) {
    await this.pool.query('DELETE FROM invites WHERE expires_at <= ?', [Date.now()]);
    await this.pool.query('INSERT INTO invites (id, vault, role, box, expires_at) VALUES (?, ?, ?, ?, ?)', [
      i.id,
      i.vault,
      i.role,
      i.box,
      i.expiresAt,
    ]);
  }

  async invite(id: Buffer, conn: Pool | PoolConnection = this.pool): Promise<Invite | null> {
    const [rows] = await conn.query<RowDataPacket[]>(
      'SELECT id, vault, role, box, expires_at FROM invites WHERE id = ? AND expires_at > ?',
      [id, Date.now()],
    );
    const r = rows[0];
    return r
      ? { id: r['id'], vault: r['vault'], role: r['role'], box: r['box'], expiresAt: Number(r['expires_at']) }
      : null;
  }
}

// ---------------------------------------------------------------------------

/** So lange gilt eine Einladung. */
export const INVITE_TTL_MS = 7 * 24 * 60 * 60 * 1000;
/** Fehlversuche je Konto und Adresse: so viele auf einmal, danach einer pro Minute. */
const LOGIN_ATTEMPTS = 10;
/** Zusätzlich je Konto über alle Adressen, denn ein TOTP-Code hat nur sechs Stellen: danach einer alle fünf Minuten. */
const TOTP_ATTEMPTS = 10;

/** Was die Verbindung eines Clients für die Kontobefehle mitbringt. */
export interface AccountContext {
  account: Account | null;
  /** Client-IP, `undefined` wenn unbekannt. */
  ip: string | undefined;
  /** Für Passkeys: unter welcher Adresse der Client den Server erreicht. */
  rp: RelyingParty;
}

/** Wirkung auf laufende Verbindungen; umgesetzt vom SyncServer. */
export interface AccountHooks {
  vaultHash(vault: Buffer): Buffer;
  /** Wirft, wenn der Server keine neue Familie mehr aufnimmt. */
  checkCapacity(vault: Buffer): Promise<void>;
  /** Trennt die laufenden Verbindungen eines Kontos, dessen Sitzungen beendet sind. */
  disconnect(account: Account): void;
  /** Das letzte Mitglied ist gegangen: Daten der Familie löschen. */
  deleteFamily(vault: Buffer): Promise<void>;
}

const sha256 = (b: Buffer) => createHash('sha256').update(b).digest();
const fail = (code: number, message: string) => new ProtocolError(code, message);

export class Accounts {
  private readonly store: AccountStore;
  private readonly hooks: AccountHooks;
  private readonly failures = new Map<string, TokenBucket>();
  private readonly verifier = new PasskeyVerifier();

  constructor(store: AccountStore, hooks: AccountHooks) {
    this.store = store;
    this.hooks = hooks;
  }

  /** Vergisst Fehlversuche, die nicht mehr zählen. */
  sweep(now = Date.now()): void {
    for (const [k, b] of this.failures) if (b.full(now)) this.failures.delete(k);
    this.verifier.sweep(now);
  }

  /**
   * Führt einen Befehl aus und liefert die Antwort. Setzt bei `session`,
   * `login`, `passkey-login` und `register` das Konto der Verbindung.
   */
  async handle(ctx: AccountContext, req: Record<string, unknown>): Promise<Record<string, unknown>> {
    switch (req['op']) {
      case 'register': {
        const user = userOf(req);
        const auth = bytes(req, 'auth', 32);
        const box = boxOf(req);
        const inviteId = req['invite'] === undefined ? null : sha256(bytes(req, 'invite', 16));
        const vault = this.hooks.vaultHash(bytes(req, 'vault', 16));
        if (!inviteId) await this.hooks.checkCapacity(vault);
        const account: Account = {
          id: randomBytes(8).toString('hex'),
          user,
          vault,
          role: 'parent',
          auth: sha256(auth),
          box,
          totp: null,
        };
        switch (await this.store.create(account, inviteId)) {
          case 'userTaken':
            throw fail(ErrorCode.userTaken, 'Dieser Benutzername ist schon vergeben');
          case 'inviteInvalid':
            throw inviteInvalid();
          case 'vaultTaken':
            throw fail(ErrorCode.forbidden, 'Diese Familie hat schon Mitglieder. Lass dich von ihnen einladen.');
        }
        return this.signIn(ctx, account);
      }
      case 'login': {
        const user = userOf(req);
        const account = await this.checkPassword(ctx, user, bytes(req, 'auth', 32));
        if (account.totp) await this.checkTotp(account, account.totp, req['code']);
        this.failures.delete(attemptsKey(ctx, user));
        return { ...(await this.signIn(ctx, account)), box: account.box };
      }
      case 'session': {
        ctx.account = await this.store.bySession(sha256(bytes(req, 'token', 32)));
        if (!ctx.account) throw fail(ErrorCode.sessionInvalid, 'Bitte neu anmelden');
        return { id: ctx.account.id, role: ctx.account.role };
      }
      case 'logout':
        await this.store.removeSession(sha256(bytes(req, 'token', 32)));
        return {};
      case 'invitation': {
        const invite = await this.store.invite(sha256(bytes(req, 'invite', 16)));
        if (!invite) throw inviteInvalid();
        return { box: invite.box };
      }
      case 'invite': {
        const { vault } = await this.requireParent(ctx);
        const role = roleOf(req);
        const expiresAt = Date.now() + INVITE_TTL_MS;
        await this.store.addInvite({ id: sha256(bytes(req, 'invite', 16)), vault, role, box: boxOf(req), expiresAt });
        return { expiresAt };
      }
      case 'members': {
        const { vault } = this.require(ctx);
        const members = await this.store.members(vault);
        return { members: members.map(({ id, user, role }) => ({ id, user, role })) };
      }
      case 'password': {
        const { user } = this.require(ctx);
        const account = await this.checkPassword(ctx, user, bytes(req, 'auth', 32));
        this.failures.delete(attemptsKey(ctx, user));
        await this.store.setPassword(account.id, sha256(bytes(req, 'newAuth', 32)), boxOf(req));
        this.hooks.disconnect(account);
        return this.signIn(ctx, account);
      }
      case 'role': {
        const target = await this.memberOf(await this.requireParent(ctx), req);
        if (target && !(await this.store.setRole(target, roleOf(req)))) throw lastParent();
        return {};
      }
      case 'remove': {
        const me = await this.requireParent(ctx);
        const target = await this.memberOf(me, req);
        if (!target) return {};
        const rest = await this.store.remove(target);
        if (rest === null) throw lastParent();
        if (rest === 0) await this.hooks.deleteFamily(me.vault);
        else this.hooks.disconnect(target);
        return {};
      }
      case 'security': {
        const { id } = this.require(ctx);
        const totp = (await this.current(ctx)).totp;
        const passkeys = await this.store.passkeys(id);
        return {
          totp: totp !== null,
          recovery: totp?.recovery.length ?? 0,
          passkeys: passkeys.map((k) => ({ id: k.id, name: k.name, createdAt: k.createdAt })),
        };
      }
      case 'totp-enable': {
        const account = await this.reauthenticate(ctx, req);
        const secret = bytes(req, 'secret', 20);
        const step = totpStep(secret, text(req, 'code', 20), 0);
        if (step === null) throw codeInvalid();
        const recovery = newRecoveryCodes();
        await this.store.setTotp(account.id, { secret, step, recovery: recovery.map(recoveryHash) });
        return { recovery };
      }
      case 'totp-disable':
        await this.store.setTotp((await this.reauthenticate(ctx, req)).id, null);
        return {};
      case 'passkey-options': {
        const account = this.require(ctx);
        return this.verifier.registrationOptions(ctx.rp, account, await this.store.passkeys(account.id));
      }
      case 'passkey-add': {
        const account = await this.reauthenticate(ctx, req);
        const verified = await this.verifier.verifyRegistration(ctx.rp, account.id, req['response']);
        await this.store.addPasskey({
          ...verified,
          account: account.id,
          rpId: ctx.rp.id,
          name: text(req, 'name', 100),
          box: boxOf(req),
          createdAt: Date.now(),
        });
        return {};
      }
      case 'passkey-remove':
        await this.store.removePasskey(this.require(ctx).id, text(req, 'id', 1400));
        return {};
      case 'passkey-login-options':
        return this.verifier.loginOptions(ctx.rp);
      case 'passkey-login': {
        const passkey = await this.verifier.verifyLogin(ctx.rp, req['response'], this.store);
        const account = (await this.store.byId(passkey.account))!;
        // Ein Passkey ist schon für sich zwei Faktoren: Gerät und Entsperren.
        return { ...(await this.signIn(ctx, account)), user: account.user, box: passkey.box };
      }
    }
    throw fail(ErrorCode.badRequest, 'Unbekannter Befehl');
  }

  private require(ctx: AccountContext): Account {
    if (!ctx.account) throw fail(ErrorCode.sessionInvalid, 'Bitte anmelden');
    return ctx.account;
  }

  /** Frisch gelesen: Rolle und zweiter Faktor können sich seit der Anmeldung geändert haben. */
  private async current(ctx: AccountContext): Promise<Account> {
    const account = await this.store.byId(this.require(ctx).id);
    if (!account) throw fail(ErrorCode.sessionInvalid, 'Bitte neu anmelden');
    return account;
  }

  private async requireParent(ctx: AccountContext): Promise<Account> {
    const account = await this.current(ctx);
    if (account.role !== 'parent') throw fail(ErrorCode.forbidden, 'Das dürfen nur Elternteile');
    return account;
  }

  private async memberOf(me: Account, req: Record<string, unknown>): Promise<Account | undefined> {
    return (await this.store.members(me.vault)).find((m) => m.id === req['id']);
  }

  /** Für Änderungen an der Anmeldung: Ein offen liegendes Gerät genügt nicht. */
  private async reauthenticate(ctx: AccountContext, req: Record<string, unknown>): Promise<Account> {
    const { user } = this.require(ctx);
    const account = await this.checkPassword(ctx, user, bytes(req, 'auth', 32));
    this.failures.delete(attemptsKey(ctx, user));
    return account;
  }

  private async signIn(ctx: AccountContext, account: Account): Promise<Record<string, unknown>> {
    const token = randomBytes(32);
    await this.store.addSession(account.id, sha256(token));
    ctx.account = account;
    return { id: account.id, role: account.role, token: token.toString('base64') };
  }

  /** Zieht einen Versuch ab. Vor der Prüfung, sonst liefen viele gleichzeitige durch. */
  private attempt(key: string, burst: number, perSecond: number): void {
    let tries = this.failures.get(key);
    if (!tries) this.failures.set(key, (tries = new TokenBucket(burst, perSecond)));
    if (!tries.take()) throw fail(ErrorCode.rateLimited, 'Zu viele Fehlversuche. Bitte warte ein paar Minuten.');
  }

  /** Nach vollständigem Erfolg gibt der Aufrufer die Versuche wieder frei. */
  private async checkPassword(ctx: AccountContext, user: string, auth: Buffer): Promise<Account> {
    this.attempt(attemptsKey(ctx, user), LOGIN_ATTEMPTS, 1 / 60);
    const account = await this.store.byUser(user);
    if (!account || !timingSafeEqual(account.auth, sha256(auth))) {
      throw fail(ErrorCode.loginFailed, 'Benutzername oder Passwort ist falsch');
    }
    return account;
  }

  /** Prüft und verbraucht einen TOTP- oder Wiederherstellungscode. */
  private async checkTotp(account: Account, totp: Totp, input: unknown): Promise<void> {
    if (typeof input !== 'string' || input === '') {
      throw fail(ErrorCode.totpRequired, 'Bitte den Code aus deiner Authenticator-App eingeben');
    }
    const key = `totp|${account.id}`;
    this.attempt(key, TOTP_ATTEMPTS, 1 / 300);
    let after: Totp;
    const step = totpStep(totp.secret, input, totp.step);
    if (step !== null) {
      after = { ...totp, step };
    } else {
      const hash = recoveryHash(input);
      if (!totp.recovery.includes(hash)) throw codeInvalid();
      after = { ...totp, recovery: totp.recovery.filter((h) => h !== hash) };
    }
    if (!(await this.store.useTotp(account.id, totp, after))) throw codeInvalid();
    this.failures.delete(key);
  }
}

function attemptsKey(ctx: AccountContext, user: string): string {
  return `login|${user}|${ctx.ip ?? ''}`;
}

const recoveryHash = (code: string) => sha256(Buffer.from(normalizeRecoveryCode(code))).toString('hex');

function codeInvalid(): ProtocolError {
  return fail(ErrorCode.codeInvalid, 'Der Code ist falsch oder abgelaufen');
}

function lastParent(): ProtocolError {
  return fail(ErrorCode.forbidden, 'Die Familie braucht mindestens ein Elternteil');
}

function roleOf(req: Record<string, unknown>): Role {
  const role = req['role'];
  if (role !== 'parent' && role !== 'child') throw fail(ErrorCode.badRequest, 'Feld role ist ungültig');
  return role;
}

function inviteInvalid(): ProtocolError {
  return fail(ErrorCode.inviteInvalid, 'Diese Einladung ist abgelaufen oder wurde schon benutzt');
}

function text(req: Record<string, unknown>, name: string, max: number): string {
  const v = req[name];
  if (typeof v !== 'string' || v.length === 0 || v.length > max) {
    throw fail(ErrorCode.badRequest, `Feld ${name} fehlt oder ist ungültig`);
  }
  return v;
}

function bytes(req: Record<string, unknown>, name: string, length: number): Buffer {
  const b = Buffer.from(text(req, name, 100), 'base64');
  if (b.length !== length) throw fail(ErrorCode.badRequest, `Feld ${name} ist ungültig`);
  return b;
}

function boxOf(req: Record<string, unknown>): string {
  const box = text(req, 'box', 512);
  if (!/^[A-Za-z0-9+/=]+$/.test(box)) throw fail(ErrorCode.badRequest, 'Feld box ist ungültig');
  return box;
}

/** Kleinbuchstaben, damit es keine zwei Schreibweisen gibt; auch E-Mail-Adressen. */
function userOf(req: Record<string, unknown>): string {
  const user = text(req, 'user', 64);
  if (!/^[a-z0-9._@+-]{3,64}$/.test(user)) throw fail(ErrorCode.badRequest, 'Ungültiger Benutzername');
  return user;
}
