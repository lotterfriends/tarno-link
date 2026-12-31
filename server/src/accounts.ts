import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';

import type { Table } from './db.ts';
import { TokenBucket } from './limits.ts';
import { PasskeyVerifier } from './passkeys.ts';
import type { Passkey, RelyingParty } from './passkeys.ts';
import { ErrorCode, ProtocolError } from './protocol.ts';
import type { ShareCommands } from './shares.ts';
import type { Conn, Dialect, Row, Sql } from './sql.ts';
import { newRecoveryCodes, normalizeRecoveryCode, totpStep } from './totp.ts';
import type { WebFetcher } from './web-fetch.ts';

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

/**
 * Eigener Bereich neben den Daten der Familie, ein Vault für Listen, die nicht
 * alle sehen sollen. `personal`: nur für ein Konto. `parents`: für alle mit der
 * Rolle Elternteil.
 */
export type AreaKind = 'personal' | 'parents';

export type AreaOwner = Pick<Account, 'id' | 'vault'>;

export interface Area {
  /** Gehashte Vault-ID. */
  vault: Buffer;
  /** Sein Sync-Code, verschlüsselt mit dem der Familie. */
  box: string;
}

/**
 * Zugang für ein Gerät ohne eigenes Mitglied, etwa Home Assistant. Ein Elternteil
 * richtet ihn ein und zieht ihn zurück. Er kommt an die Daten der Familie und mit
 * [parents] an den Bereich der Eltern, nie an persönliche Bereiche, und kann
 * nichts verwalten.
 */
export interface Access {
  /** SHA-256 der ID, die wie bei Einladungen aus dem Code des Zugangs entsteht. */
  id: Buffer;
  vault: Buffer;
  parents: boolean;
  /** Die Sync-Codes, verschlüsselt mit dem Code des Zugangs. */
  box: string;
  /** Konto, das ihn eingerichtet hat. Verliert es die Rolle Elternteil, verfällt der Zugang. */
  creator: string;
  createdAt: number;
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
   * übrigen Mitglieder. Mit dem letzten Konto verfallen auch die Einladungen und Zugänge.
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
  area(kind: AreaKind, account: AreaOwner): Promise<Area | null>;
  /**
   * Legt den Bereich an. Gibt es ihn schon, bleibt er und wird geliefert.
   * `null`, wenn der Vault schon ein anderer Bereich ist.
   */
  addArea(kind: AreaKind, account: Account, area: Area): Promise<Area | null>;
  /** IDs der Konten, die an den Bereich [vault] dürfen; `null`, wenn er keiner ist. */
  areaMembers(vault: Buffer): Promise<string[] | null>;
  addAccess(access: Access): Promise<void>;
  access(id: Buffer): Promise<Access | null>;
  /** Der älteste zuerst. */
  accesses(vault: Buffer): Promise<Access[]>;
  removeAccess(id: Buffer): Promise<void>;
}

// ---------------------------------------------------------------------------

export class MemoryAccounts implements AccountStore {
  private readonly accounts = new Map<string, Account>();
  private readonly sessions = new Map<string, string>();
  private readonly keys = new Map<string, Passkey>();
  private readonly invites = new Map<string, Invite>();
  /** Nach Art und Konto bzw. Familie, siehe [areaKey]. */
  private readonly areas = new Map<string, Area>();
  private readonly devices = new Map<string, Access>();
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
    if (rest.length === 0) this.dropInvitesAndAccesses(account.vault);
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
    this.areas.delete(`personal|${id}`);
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

  async area(kind: AreaKind, account: AreaOwner) {
    return this.areas.get(areaKey(kind, account)) ?? null;
  }

  async addArea(kind: AreaKind, account: Account, area: Area) {
    const old = await this.area(kind, account);
    if (old) return old;
    if (await this.areaMembers(area.vault)) return null;
    this.areas.set(areaKey(kind, account), area);
    return area;
  }

  async areaMembers(vault: Buffer) {
    for (const [key, area] of this.areas) {
      if (!area.vault.equals(vault)) continue;
      const [kind, owner] = key.split('|') as [AreaKind, string];
      if (kind === 'personal') return [owner];
      const family = await this.members(Buffer.from(owner, 'hex'));
      return family.filter((m) => m.role === 'parent').map((m) => m.id);
    }
    return null;
  }

  /** Alles, was zu [vault] gehört (beim Ablauf des Vaults). */
  async dropVault(vault: Buffer) {
    for (const a of await this.members(vault)) this.drop(a.id);
    this.areas.delete(`parents|${vault.toString('hex')}`);
    this.dropInvitesAndAccesses(vault);
  }

  private dropInvitesAndAccesses(vault: Buffer) {
    for (const [k, i] of this.invites) if (i.vault.equals(vault)) this.invites.delete(k);
    for (const [k, a] of this.devices) if (a.vault.equals(vault)) this.devices.delete(k);
  }

  async addAccess(access: Access) {
    this.devices.set(access.id.toString('hex'), access);
  }

  async access(id: Buffer) {
    return this.devices.get(id.toString('hex')) ?? null;
  }

  async accesses(vault: Buffer) {
    return [...this.devices.values()].filter((a) => a.vault.equals(vault));
  }

  async removeAccess(id: Buffer) {
    this.devices.delete(id.toString('hex'));
  }
}

// ---------------------------------------------------------------------------

function areaKey(kind: AreaKind, account: AreaOwner): string {
  return `${kind}|${kind === 'personal' ? account.id : account.vault.toString('hex')}`;
}

export const accountTables = (d: Dialect): Table[] => [
  {
    name: 'accounts',
    columns: [
      `nr ${d.serial}`,
      `id ${d.ascii(16)} NOT NULL UNIQUE`,
      `username ${d.ascii(64)} NOT NULL UNIQUE`,
      `vault ${d.bytes(32)} NOT NULL`,
      `role ${d.ascii(16)} NOT NULL`,
      `auth ${d.bytes(32)} NOT NULL`,
      `box ${d.ascii(512)} NOT NULL`,
      `totp ${d.ascii(4000)}`,
      `created_at ${d.time}`,
      'FOREIGN KEY (vault) REFERENCES vaults (id) ON DELETE CASCADE',
    ],
    indexes: { by_vault: 'vault' },
  },
  {
    name: 'sessions',
    columns: [
      `token ${d.bytes(32)} NOT NULL PRIMARY KEY`,
      `account ${d.ascii(16)} NOT NULL`,
      `created_at ${d.time}`,
      'FOREIGN KEY (account) REFERENCES accounts (id) ON DELETE CASCADE',
    ],
    indexes: { by_account: 'account' },
  },
  {
    name: 'passkeys',
    columns: [
      `nr ${d.serial}`,
      `id ${d.ascii(1400)} NOT NULL UNIQUE`,
      `account ${d.ascii(16)} NOT NULL`,
      `rp_id ${d.ascii(255)} NOT NULL`,
      `name ${d.text(100)} NOT NULL`,
      `public_key ${d.blob} NOT NULL`,
      `counter ${d.big} NOT NULL`,
      `box ${d.ascii(512)} NOT NULL`,
      `created_at ${d.big} NOT NULL`,
      'FOREIGN KEY (account) REFERENCES accounts (id) ON DELETE CASCADE',
    ],
    indexes: { by_account: 'account' },
  },
  {
    name: 'invites',
    columns: [
      `id ${d.bytes(32)} NOT NULL PRIMARY KEY`,
      `vault ${d.bytes(32)} NOT NULL`,
      `role ${d.ascii(16)} NOT NULL`,
      `box ${d.ascii(512)} NOT NULL`,
      `expires_at ${d.big} NOT NULL`,
      'FOREIGN KEY (vault) REFERENCES vaults (id) ON DELETE CASCADE',
    ],
    indexes: { by_vault: 'vault' },
  },
  {
    name: 'accesses',
    columns: [
      `nr ${d.serial}`,
      `id ${d.bytes(32)} NOT NULL UNIQUE`,
      `vault ${d.bytes(32)} NOT NULL`,
      'parents BOOLEAN NOT NULL',
      `box ${d.ascii(512)} NOT NULL`,
      `creator ${d.ascii(16)} NOT NULL`,
      `created_at ${d.big} NOT NULL`,
      'FOREIGN KEY (vault) REFERENCES vaults (id) ON DELETE CASCADE',
    ],
    indexes: { by_vault: 'vault' },
  },
  {
    // `vault` ohne Fremdschlüssel: Läuft der Vault ab, bleibt der Sync-Code, und
    // die Geräte laden ihre Daten neu hoch.
    name: 'personal_vaults',
    columns: [
      `account ${d.ascii(16)} NOT NULL PRIMARY KEY`,
      `vault ${d.bytes(32)} NOT NULL UNIQUE`,
      `box ${d.ascii(512)} NOT NULL`,
      'FOREIGN KEY (account) REFERENCES accounts (id) ON DELETE CASCADE',
    ],
  },
  {
    name: 'parent_vaults',
    columns: [
      `family ${d.bytes(32)} NOT NULL PRIMARY KEY`,
      `vault ${d.bytes(32)} NOT NULL UNIQUE`,
      `box ${d.ascii(512)} NOT NULL`,
      'FOREIGN KEY (family) REFERENCES vaults (id) ON DELETE CASCADE',
    ],
  },
];

/** Tabelle eines Bereichs und die Spalte, zu der er gehört. */
const areaTable = {
  personal: { table: 'personal_vaults', owner: 'account' },
  parents: { table: 'parent_vaults', owner: 'family' },
} as const;

const SELECT = 'SELECT a.id, a.username, a.vault, a.role, a.auth, a.box, a.totp FROM accounts a';

function totpToJson(t: Totp | null): string | null {
  return t && JSON.stringify({ secret: t.secret.toString('base64'), step: t.step, recovery: t.recovery });
}

function totpFromJson(json: string | null): Totp | null {
  if (!json) return null;
  const j = JSON.parse(json);
  return { secret: Buffer.from(j.secret, 'base64'), step: j.step, recovery: j.recovery };
}

function passkeyOf(r: Row): Passkey {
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

function accessOf(r: Row): Access {
  return {
    id: r['id'],
    vault: r['vault'],
    parents: Boolean(r['parents']),
    box: r['box'],
    creator: r['creator'],
    createdAt: Number(r['created_at']),
  };
}

function accountOf(row: Row | undefined): Account | null {
  if (!row) return null;
  return {
    id: row['id'],
    user: row['username'],
    vault: row['vault'],
    role: row['role'],
    auth: row['auth'],
    box: row['box'],
    totp: totpFromJson(row['totp']),
  };
}

export class SqlAccounts implements AccountStore {
  private readonly sql: Sql;
  private readonly touchVault: (vault: Buffer) => Promise<void>;

  /** [touchVault] legt den Vault an, falls er fehlt. */
  constructor(sql: Sql, touchVault: (vault: Buffer) => Promise<void>) {
    this.sql = sql;
    this.touchVault = touchVault;
  }

  private async one(where: string, value: unknown): Promise<Account | null> {
    const { rows } = await this.sql.query(`${SELECT} ${where}`, [value]);
    return accountOf(rows[0]);
  }

  byId(id: string) {
    return this.one('WHERE a.id = ?', id);
  }

  byUser(user: string) {
    return this.one('WHERE a.username = ?', user);
  }

  bySession(token: Buffer) {
    return this.one('JOIN sessions s ON s.account = a.id WHERE s.token = ?', token);
  }

  /** Läuft, solange die Zeile des Vaults gesperrt ist: Änderungen an einer Familie nacheinander. */
  private locked<T>(vault: Buffer, action: (conn: Conn) => Promise<T>): Promise<T> {
    return this.sql.transaction(async (conn) => {
      await conn.query(`SELECT id FROM vaults WHERE id = ? ${this.sql.dialect.forUpdate}`, [vault]);
      return action(conn);
    });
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
          const { affected } = await conn.query(
            'DELETE FROM invites WHERE id = ? AND vault = ? AND expires_at > ?',
            [inviteId, account.vault, Date.now()],
          );
          if (affected !== 1) return 'inviteInvalid';
        } else {
          const { rows } = await conn.query('SELECT id FROM accounts WHERE vault = ? LIMIT 1', [
            account.vault,
          ]);
          if (rows.length) return 'vaultTaken';
        }
        await conn.query('INSERT INTO accounts (id, username, vault, role, auth, box) VALUES (?, ?, ?, ?, ?, ?)', [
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
      if (this.sql.isDuplicate(e)) return 'userTaken';
      throw e;
    }
  }

  async setPassword(id: string, auth: Buffer, box: string) {
    await this.sql.query('UPDATE accounts SET auth = ?, box = ? WHERE id = ?', [auth, box, id]);
    await this.sql.query('DELETE FROM sessions WHERE account = ?', [id]);
  }

  async members(vault: Buffer) {
    const { rows } = await this.sql.query(`${SELECT} WHERE a.vault = ? ORDER BY a.nr`, [vault]);
    return rows.map((r) => accountOf(r)!);
  }

  private async others(conn: Conn, account: Account): Promise<{ count: number; parents: number }> {
    const { rows } = await conn.query(
      "SELECT COUNT(*) AS n, COALESCE(SUM(CASE WHEN role = 'parent' THEN 1 ELSE 0 END), 0) AS p FROM accounts WHERE vault = ? AND id <> ?",
      [account.vault, account.id],
    );
    return { count: Number(rows[0]!['n']), parents: Number(rows[0]!['p']) };
  }

  remove(account: Account) {
    return this.locked(account.vault, async (conn) => {
      const rest = await this.others(conn, account);
      if (rest.count > 0 && rest.parents === 0) return null;
      await conn.query('DELETE FROM accounts WHERE id = ?', [account.id]);
      if (rest.count === 0) {
        await conn.query('DELETE FROM invites WHERE vault = ?', [account.vault]);
        await conn.query('DELETE FROM accesses WHERE vault = ?', [account.vault]);
      }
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
    await this.sql.query('UPDATE accounts SET totp = ? WHERE id = ?', [totpToJson(totp), id]);
  }

  async useTotp(id: string, before: Totp, after: Totp) {
    const { affected } = await this.sql.query(
      'UPDATE accounts SET totp = ? WHERE id = ? AND totp = ?',
      [totpToJson(after), id, totpToJson(before)],
    );
    return affected === 1;
  }

  async addPasskey(k: Passkey) {
    await this.sql.query(
      'INSERT INTO passkeys (id, account, rp_id, name, public_key, counter, box, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [k.id, k.account, k.rpId, k.name, k.publicKey, k.counter, k.box, k.createdAt],
    );
  }

  async passkey(id: string) {
    const { rows } = await this.sql.query('SELECT * FROM passkeys WHERE id = ?', [id]);
    return rows[0] ? passkeyOf(rows[0]) : null;
  }

  async passkeys(accountId: string) {
    const { rows } = await this.sql.query('SELECT * FROM passkeys WHERE account = ? ORDER BY nr', [
      accountId,
    ]);
    return rows.map(passkeyOf);
  }

  async setPasskeyCounter(id: string, counter: number) {
    await this.sql.query('UPDATE passkeys SET counter = ? WHERE id = ?', [counter, id]);
  }

  async removePasskey(accountId: string, id: string) {
    await this.sql.query('DELETE FROM passkeys WHERE account = ? AND id = ?', [accountId, id]);
  }

  async addSession(accountId: string, token: Buffer) {
    await this.sql.query('INSERT INTO sessions (token, account) VALUES (?, ?)', [token, accountId]);
  }

  async removeSession(token: Buffer) {
    await this.sql.query('DELETE FROM sessions WHERE token = ?', [token]);
  }

  async addInvite(i: Invite) {
    await this.sql.query('DELETE FROM invites WHERE expires_at <= ?', [Date.now()]);
    await this.sql.query('INSERT INTO invites (id, vault, role, box, expires_at) VALUES (?, ?, ?, ?, ?)', [
      i.id,
      i.vault,
      i.role,
      i.box,
      i.expiresAt,
    ]);
  }

  async invite(id: Buffer, conn: Conn = this.sql): Promise<Invite | null> {
    const { rows } = await conn.query(
      'SELECT id, vault, role, box, expires_at FROM invites WHERE id = ? AND expires_at > ?',
      [id, Date.now()],
    );
    const r = rows[0];
    return r
      ? { id: r['id'], vault: r['vault'], role: r['role'], box: r['box'], expiresAt: Number(r['expires_at']) }
      : null;
  }

  async area(kind: AreaKind, account: AreaOwner): Promise<Area | null> {
    const { table, owner } = areaTable[kind];
    const { rows } = await this.sql.query(`SELECT vault, box FROM ${table} WHERE ${owner} = ?`, [
      kind === 'personal' ? account.id : account.vault,
    ]);
    return rows[0] ? { vault: rows[0]['vault'], box: rows[0]['box'] } : null;
  }

  async addArea(kind: AreaKind, account: Account, { vault, box }: Area) {
    const { table, owner } = areaTable[kind];
    // Je Tabelle gibt es einen Vault nur einmal, in der anderen auch nicht.
    if (!(await this.areaMembers(vault))) {
      try {
        await this.sql.query(`INSERT INTO ${table} (${owner}, vault, box) VALUES (?, ?, ?)`, [
          kind === 'personal' ? account.id : account.vault,
          vault,
          box,
        ]);
      } catch (e) {
        // Ein anderes Gerät war schneller, oder der Vault ist vergeben.
        if (!this.sql.isDuplicate(e)) throw e;
      }
    }
    return this.area(kind, account);
  }

  async areaMembers(vault: Buffer): Promise<string[] | null> {
    const personal = await this.sql.query('SELECT account FROM personal_vaults WHERE vault = ?', [vault]);
    if (personal.rows[0]) return [personal.rows[0]['account']];
    const parents = await this.sql.query('SELECT family FROM parent_vaults WHERE vault = ?', [vault]);
    if (!parents.rows[0]) return null;
    const { rows } = await this.sql.query("SELECT id FROM accounts WHERE vault = ? AND role = 'parent'", [
      parents.rows[0]['family'],
    ]);
    return rows.map((r) => r['id']);
  }

  async addAccess(a: Access) {
    await this.sql.query('INSERT INTO accesses (id, vault, parents, box, creator, created_at) VALUES (?, ?, ?, ?, ?, ?)', [
      a.id,
      a.vault,
      a.parents,
      a.box,
      a.creator,
      a.createdAt,
    ]);
  }

  async access(id: Buffer) {
    const { rows } = await this.sql.query('SELECT * FROM accesses WHERE id = ?', [id]);
    return rows[0] ? accessOf(rows[0]) : null;
  }

  async accesses(vault: Buffer) {
    const { rows } = await this.sql.query('SELECT * FROM accesses WHERE vault = ? ORDER BY nr', [vault]);
    return rows.map(accessOf);
  }

  async removeAccess(id: Buffer) {
    await this.sql.query('DELETE FROM accesses WHERE id = ?', [id]);
  }
}

// ---------------------------------------------------------------------------

/** So lange gilt eine Einladung. */
export const INVITE_TTL_MS = 7 * 24 * 60 * 60 * 1000;
/** Zugänge je Familie. */
export const MAX_ACCESSES = 20;
/** Fehlversuche je Konto und Adresse: so viele auf einmal, danach einer pro Minute. */
const LOGIN_ATTEMPTS = 10;
/** Zusätzlich je Konto über alle Adressen, denn ein TOTP-Code hat nur sechs Stellen: danach einer alle fünf Minuten. */
const TOTP_ATTEMPTS = 10;
/** Abrufe fremder Seiten je Konto und je Adresse (ein Rezept braucht zwei, eine Bildersuche bis zu 21): danach einer alle zehn Sekunden. */
export const FETCHES = 60;

/** Was die Verbindung eines Clients für die Kontobefehle mitbringt. */
export interface AccountContext {
  account: Account | null;
  /** Statt eines Kontos, siehe [Access]. */
  access: Access | null;
  /** Client-IP, `undefined` wenn unbekannt. */
  ip: string | undefined;
  /** Für Passkeys: unter welcher Adresse der Client den Server erreicht. */
  rp: RelyingParty;
}

/** Wirkung auf laufende Verbindungen; umgesetzt vom SyncServer. */
export interface AccountHooks {
  vaultHash(vault: Buffer): Buffer;
  /** Wirft, wenn der Server diese Familie nicht (mehr) aufnimmt. */
  checkCapacity(vault: Buffer): Promise<void>;
  /** Trennt die laufenden Verbindungen eines Kontos, dessen Sitzungen beendet sind. */
  disconnect(account: Account): void;
  /** Trennt die laufenden Verbindungen eines zurückgezogenen Zugangs. */
  disconnectAccess(access: Access): void;
  /** Trennt [account] vom Bereich [vault], auf den es keinen Zugriff mehr hat. */
  leaveArea(account: Account, vault: Buffer): void;
  /** Löscht die Daten einer Familie ohne Mitglieder oder eines Bereichs. */
  deleteVault(vault: Buffer): Promise<void>;
}

const sha256 = (b: Buffer) => createHash('sha256').update(b).digest();
const fail = (code: number, message: string) => new ProtocolError(code, message);

export class Accounts {
  private readonly store: AccountStore;
  private readonly hooks: AccountHooks;
  private readonly failures = new Map<string, TokenBucket>();
  private readonly verifier = new PasskeyVerifier();

  private readonly web: WebFetcher;
  private readonly shares: ShareCommands;

  constructor(store: AccountStore, hooks: AccountHooks, web: WebFetcher, shares: ShareCommands) {
    this.store = store;
    this.hooks = hooks;
    this.web = web;
    this.shares = shares;
  }

  /** Vergisst Fehlversuche, die nicht mehr zählen. */
  sweep(now = Date.now()): void {
    for (const [k, b] of this.failures) if (b.full(now)) this.failures.delete(k);
    this.verifier.sweep(now);
  }

  /**
   * Führt einen Befehl aus und liefert die Antwort. Setzt bei `session`,
   * `login`, `passkey-login` und `register` das Konto der Verbindung, bei
   * `access` ihren Zugang.
   */
  async handle(ctx: AccountContext, req: Record<string, unknown>): Promise<Record<string, unknown>> {
    switch (req['op']) {
      case 'register': {
        const user = userOf(req);
        const auth = bytes(req, 'auth', 32);
        const box = boxOf(req);
        const inviteId = req['invite'] === undefined ? null : sha256(bytes(req, 'invite', 16));
        const vault = this.hooks.vaultHash(bytes(req, 'vault', 16));
        if (!inviteId) {
          await this.hooks.checkCapacity(vault);
          if (await this.store.areaMembers(vault)) {
            throw fail(ErrorCode.forbidden, 'Dieser Bereich kann keine Familie werden');
          }
        }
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
        return { id: ctx.account.id, role: ctx.account.role, presence: true };
      }
      case 'logout':
        await this.store.removeSession(sha256(bytes(req, 'token', 32)));
        return {};
      case 'invitation': {
        const invite = await this.store.invite(sha256(bytes(req, 'invite', 16)));
        if (!invite) throw inviteInvalid();
        return { box: invite.box, role: invite.role };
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
        if (!target) return {};
        const role = roleOf(req);
        if (!(await this.store.setRole(target, role))) throw lastParent();
        const parents = role === 'child' ? await this.store.area('parents', target) : null;
        if (parents) this.hooks.leaveArea(target, parents.vault);
        if (role === 'child') await this.revokeAccessesOf(target);
        return {};
      }
      case 'remove': {
        const me = await this.requireParent(ctx);
        const target = await this.memberOf(me, req);
        if (!target) return {};
        const personal = await this.store.area('personal', target);
        const parents = await this.store.area('parents', target);
        const rest = await this.store.remove(target);
        if (rest === null) throw lastParent();
        if (rest === 0) await this.hooks.deleteVault(me.vault);
        else {
          this.hooks.disconnect(target);
          await this.revokeAccessesOf(target);
        }
        if (personal) await this.hooks.deleteVault(personal.vault);
        if (parents && rest === 0) await this.hooks.deleteVault(parents.vault);
        return {};
      }
      case 'personal':
      case 'parents': {
        // Das erste Gerät legt den Bereich an, alle weiteren bekommen dessen
        // Schlüssel.
        const kind = req['op'];
        const account = kind === 'parents' ? await this.requireParent(ctx) : this.require(ctx);
        let area = await this.store.area(kind, account);
        if (!area) {
          const vault = this.hooks.vaultHash(bytes(req, 'vault', 16));
          const box = boxOf(req);
          // Den Vault einer Familie darf sich niemand aneignen.
          const taken = (await this.store.members(vault)).length > 0;
          area = taken ? null : await this.store.addArea(kind, account, { vault, box });
        }
        if (!area) throw fail(ErrorCode.forbidden, 'Dieser Bereich ist schon vergeben');
        return { box: area.box };
      }
      case 'access-add': {
        const { id: creator, vault } = await this.requireParent(ctx);
        if (typeof req['parents'] !== 'boolean') throw fail(ErrorCode.badRequest, 'Feld parents ist ungültig');
        const id = sha256(bytes(req, 'access', 16));
        if (await this.store.access(id)) throw fail(ErrorCode.forbidden, 'Diesen Zugang gibt es schon');
        if ((await this.store.accesses(vault)).length >= MAX_ACCESSES) {
          throw fail(ErrorCode.quotaExceeded, 'Zu viele Zugänge. Bitte zieh erst einen alten zurück.');
        }
        const access = { id, vault, parents: req['parents'], box: boxOf(req), creator, createdAt: Date.now() };
        await this.store.addAccess(access);
        return {};
      }
      case 'accesses': {
        const { vault } = await this.requireParent(ctx);
        const accesses = await this.store.accesses(vault);
        return {
          accesses: accesses.map(({ id, parents, creator, createdAt }) => ({
            id: id.toString('base64'),
            parents,
            creator,
            createdAt,
          })),
        };
      }
      case 'access-remove': {
        // Ohne `id` gibt sich ein Zugang selbst zurück.
        const access =
          req['id'] === undefined && ctx.access
            ? ctx.access
            : await this.accessOf(await this.requireParent(ctx), bytes(req, 'id', 32));
        if (!access) return {};
        await this.revokeAccess(access);
        return {};
      }
      case 'access': {
        ctx.access = await this.store.access(sha256(bytes(req, 'access', 16)));
        if (!ctx.access) throw fail(ErrorCode.sessionInvalid, 'Dieser Zugang wurde zurückgezogen');
        return { parents: ctx.access.parents, box: ctx.access.box };
      }
      case 'shares':
      case 'share-put':
      case 'share-check':
      case 'share-remove':
        return this.shares.handle(await this.current(ctx), req);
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
      case 'fetch-recipe':
        this.limitFetches(ctx);
        return this.web.recipe(text(req, 'url', 2000));
      case 'fetch-images':
        this.limitFetches(ctx);
        return this.web.images(text(req, 'url', 2000));
      case 'fetch-image':
        this.limitFetches(ctx);
        return this.web.image(text(req, 'url', 2000));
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

  private async revokeAccess(access: Access) {
    await this.store.removeAccess(access.id);
    this.hooks.disconnectAccess(access);
  }

  /** Sonst käme, wer die Familie verlassen muss, mit einem alten Link weiter hinein. */
  private async revokeAccessesOf(account: Account) {
    for (const access of await this.store.accesses(account.vault)) {
      if (access.creator === account.id) await this.revokeAccess(access);
    }
  }

  private async accessOf(me: Account, id: Buffer): Promise<Access | null> {
    const access = await this.store.access(id);
    return access?.vault.equals(me.vault) ? access : null;
  }

  /** Gilt [access] noch, und darf er an den Vault [vault]? */
  async accessMay(access: Access, vault: Buffer): Promise<boolean> {
    const now = await this.store.access(access.id);
    if (!now) return false;
    if (now.vault.equals(vault)) return true;
    // Für den Bereich der Eltern zählt nur die Familie, nicht das Konto.
    return now.parents && ((await this.store.area('parents', { id: '', vault: now.vault }))?.vault.equals(vault) ?? false);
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

  /** Auch je Adresse: Konten kann sich jeder beliebig viele anlegen. */
  private limitFetches(ctx: AccountContext): void {
    const keys = [`fetch|${this.require(ctx).id}`];
    if (ctx.ip !== undefined) keys.push(`fetch|${ctx.ip}`);
    for (const key of keys) this.attempt(key, FETCHES, 1 / 10, 'Zu viele Abrufe. Bitte warte ein paar Minuten.');
  }

  /** Zieht einen Versuch ab. Vor der Prüfung, sonst liefen viele gleichzeitige durch. */
  private attempt(
    key: string,
    burst: number,
    perSecond: number,
    message = 'Zu viele Fehlversuche. Bitte warte ein paar Minuten.',
  ): void {
    let tries = this.failures.get(key);
    if (!tries) this.failures.set(key, (tries = new TokenBucket(burst, perSecond)));
    if (!tries.take()) throw fail(ErrorCode.rateLimited, message);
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
