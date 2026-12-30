import { createHash } from 'node:crypto';

import type { Account, AccountStore } from './accounts.ts';
import type { Table } from './db.ts';
import { ErrorCode, ProtocolError } from './protocol.ts';
import { placeholders } from './sql.ts';
import type { Dialect, Row, Sql } from './sql.ts';

/**
 * Freigaben: eine Liste, die jeder mit dem Link ohne Konto ansehen kann.
 *
 * Der Link enthält hinter dem `#` einen eigenen Code. Daraus leiten App und
 * Webapp die ID der Freigabe und den Schlüssel ihrer `box` ab; der Code selbst
 * kommt nie zum Server. In der `box` steht eine Kopie dieser einen Liste, die
 * die Geräte der Familie aktuell halten. Mit dem Sync-Code der Familie hat der
 * Link nichts zu tun.
 *
 * Ist Abhaken erlaubt, legen Besucher verschlüsselte Vermerke dazu. Ein Gerät der
 * Familie überträgt sie in die Liste und löscht sie mit der nächsten Kopie.
 */
export interface Share {
  /** SHA-256 der ID aus dem Link. */
  id: Buffer;
  /** Gehashte ID des Vaults, in dem die Liste liegt (Familie oder Bereich). */
  vault: Buffer;
  /** Kennung des Inhalts: Ein Gerät sieht daran, ob die Kopie noch stimmt. */
  rev: string;
  /** Verschlüsselte Liste (Base64). */
  box: string;
  /** Dürfen Besucher abhaken? */
  check: boolean;
}

/** Vermerk eines Besuchers, was er abgehakt hat. */
export interface ShareCheck {
  nr: number;
  /** Verschlüsselt wie die Liste (Base64). */
  box: string;
  /** Eingang beim Server, ms seit 1970. */
  at: number;
}

export interface ListedShare {
  id: Buffer;
  rev: string;
  check: boolean;
  checks: ShareCheck[];
}

/** `full`: zu viele Freigaben, `denied`: gehört woandershin oder darf nicht angelegt werden. */
export type PutResult = 'ok' | 'denied' | 'full' | 'serverFull';

export interface PutLimits {
  /** Darf eine neue Freigabe entstehen und `check` sich ändern oder nur der Inhalt? */
  mayCreate: boolean;
  /** Belegung des ganzen Servers in Bytes, 0 = unbegrenzt. */
  maxTotalBytes: number;
  /** Vermerke, die in der neuen Kopie schon stecken. */
  applied: number[];
}

export interface ShareStore {
  get(id: Buffer): Promise<Share | null>;
  list(vault: Buffer): Promise<ListedShare[]>;
  put(share: Share, limits: PutLimits): Promise<PutResult>;
  /** Stellt um, ob Besucher abhaken dürfen, ohne neue Kopie. */
  setCheck(vault: Buffer, id: Buffer, check: boolean): Promise<void>;
  remove(vault: Buffer, id: Buffer): Promise<void>;
  /** Offene Vermerke, in der Reihenfolge des Eingangs. */
  checks(id: Buffer): Promise<ShareCheck[]>;
  /** `false`, wenn schon [MAX_CHECKS] offen sind oder es die Freigabe nicht mehr gibt. */
  addCheck(id: Buffer, box: string): Promise<boolean>;
}

/** Freigaben je Vault. */
export const MAX_SHARES = 50;
/** Größte `box`, das reicht für gut tausend Einträge. */
export const MAX_SHARE_BOX = 350_000;
/** Offene Vermerke je Freigabe, bis ein Gerät der Familie sie abholt. */
export const MAX_CHECKS = 300;
/** Größter Vermerk (Base64). */
export const MAX_CHECK_BOX = 1000;

function check(old: Buffer | undefined, share: Share, count: number, mayCreate: boolean): PutResult {
  if (old) return old.equals(share.vault) ? 'ok' : 'denied';
  if (!mayCreate) return 'denied';
  return count >= MAX_SHARES ? 'full' : 'ok';
}

export class MemoryShares implements ShareStore {
  private readonly shares = new Map<string, Share>();
  private readonly open = new Map<string, ShareCheck[]>();
  private nr = 0;

  async get(id: Buffer) {
    return this.shares.get(id.toString('hex')) ?? null;
  }

  async list(vault: Buffer) {
    return [...this.shares.entries()]
      .filter(([, s]) => s.vault.equals(vault))
      .map(([k, { id, rev, check }]) => ({ id, rev, check, checks: this.open.get(k) ?? [] }));
  }

  async put(share: Share, { mayCreate, applied }: PutLimits) {
    const old = await this.get(share.id);
    const result = check(old?.vault, share, (await this.list(share.vault)).length, mayCreate);
    if (result === 'ok') {
      const k = share.id.toString('hex');
      this.shares.set(k, { ...share, check: mayCreate ? share.check : old!.check });
      this.open.set(k, (this.open.get(k) ?? []).filter((c) => !applied.includes(c.nr)));
    }
    return result;
  }

  async checks(id: Buffer) {
    return this.open.get(id.toString('hex')) ?? [];
  }

  async addCheck(id: Buffer, box: string) {
    const open = this.open.get(id.toString('hex'));
    if (!open || open.length >= MAX_CHECKS) return false;
    open.push({ nr: ++this.nr, box, at: Math.max(Date.now(), (open.at(-1)?.at ?? 0) + 1) });
    return true;
  }

  async setCheck(vault: Buffer, id: Buffer, check: boolean) {
    const share = this.shares.get(id.toString('hex'));
    if (share?.vault.equals(vault)) share.check = check;
  }

  private drop(k: string) {
    this.shares.delete(k);
    this.open.delete(k);
  }

  async remove(vault: Buffer, id: Buffer) {
    if ((await this.get(id))?.vault.equals(vault)) this.drop(id.toString('hex'));
  }

  dropVault(vault: Buffer): void {
    for (const [k, s] of this.shares) if (s.vault.equals(vault)) this.drop(k);
  }
}

export const shareTables = (d: Dialect): Table[] => [
  {
    name: 'shares',
    columns: [
      `id ${d.bytes(32)} NOT NULL PRIMARY KEY`,
      `vault ${d.bytes(32)} NOT NULL`,
      `rev ${d.ascii(64)} NOT NULL`,
      `box ${d.largeBlob} NOT NULL`,
      `bytes ${d.big} NOT NULL`,
      'allow_check BOOLEAN NOT NULL DEFAULT FALSE',
      'FOREIGN KEY (vault) REFERENCES vaults (id) ON DELETE CASCADE',
    ],
    indexes: { by_vault: 'vault' },
  },
  {
    name: 'share_checks',
    columns: [
      `nr ${d.serial}`,
      `share ${d.bytes(32)} NOT NULL`,
      `box ${d.ascii(MAX_CHECK_BOX)} NOT NULL`,
      `at_ms ${d.big} NOT NULL`,
      'FOREIGN KEY (share) REFERENCES shares (id) ON DELETE CASCADE',
    ],
    indexes: { by_share: 'share' },
  },
];

const checkOf = (r: Row): ShareCheck => ({ nr: Number(r['nr']), box: r['box'], at: Number(r['at_ms']) });

export class SqlShares implements ShareStore {
  private readonly sql: Sql;
  private readonly totalBytes: () => Promise<number>;
  private readonly added: (bytes: number) => void;

  constructor(sql: Sql, totalBytes: () => Promise<number>, added: (bytes: number) => void) {
    this.sql = sql;
    this.totalBytes = totalBytes;
    this.added = added;
  }

  async get(id: Buffer): Promise<Share | null> {
    const { rows } = await this.sql.query('SELECT id, vault, rev, box, allow_check FROM shares WHERE id = ?', [id]);
    const r = rows[0];
    return r
      ? {
          id: r['id'],
          vault: r['vault'],
          rev: r['rev'],
          box: r['box'].toString('base64'),
          check: Boolean(r['allow_check']),
        }
      : null;
  }

  async list(vault: Buffer) {
    const { rows } = await this.sql.query('SELECT id, rev, allow_check FROM shares WHERE vault = ?', [vault]);
    const open = await this.sql.query(
      'SELECT c.share, c.nr, c.box, c.at_ms FROM share_checks c JOIN shares s ON s.id = c.share WHERE s.vault = ? ORDER BY c.nr',
      [vault],
    );
    return rows.map((r) => ({
      id: r['id'] as Buffer,
      rev: r['rev'] as string,
      check: Boolean(r['allow_check']),
      checks: open.rows.filter((c) => (c['share'] as Buffer).equals(r['id'])).map(checkOf),
    }));
  }

  async checks(id: Buffer) {
    const { rows } = await this.sql.query('SELECT nr, box, at_ms FROM share_checks WHERE share = ? ORDER BY nr', [id]);
    return rows.map(checkOf);
  }

  addCheck(id: Buffer, box: string): Promise<boolean> {
    return this.sql.transaction(async (conn) => {
      const share = await conn.query(`SELECT id FROM shares WHERE id = ? ${this.sql.dialect.forUpdate}`, [id]);
      const { rows } = await conn.query('SELECT COUNT(*) AS n, MAX(at_ms) AS last FROM share_checks WHERE share = ?', [id]);
      if (!share.rows[0] || Number(rows[0]!['n']) >= MAX_CHECKS) return false;
      // Streng aufsteigend: Die Geräte merken sich daran, was sie schon übertragen haben.
      const at = Math.max(Date.now(), Number(rows[0]!['last'] ?? 0) + 1);
      await conn.query('INSERT INTO share_checks (share, box, at_ms) VALUES (?, ?, ?)', [id, box, at]);
      return true;
    });
  }

  async put(share: Share, { mayCreate, maxTotalBytes, applied }: PutLimits): Promise<PutResult> {
    const box = Buffer.from(share.box, 'base64');
    const total = maxTotalBytes > 0 ? await this.totalBytes() : 0;
    const { forUpdate, onConflict } = this.sql.dialect;
    let added = 0;
    const result = await this.sql.transaction(async (conn): Promise<PutResult> => {
      // Sperrt den Vault: Änderungen an seinen Freigaben laufen nacheinander.
      const vault = await conn.query(`SELECT deleted FROM vaults WHERE id = ? ${forUpdate}`, [share.vault]);
      if (!vault.rows[0] || vault.rows[0]['deleted']) return 'denied';
      const old = (await conn.query('SELECT vault, bytes, allow_check FROM shares WHERE id = ?', [share.id])).rows[0];
      const count = await conn.query('SELECT COUNT(*) AS n FROM shares WHERE vault = ?', [share.vault]);
      const result = check(old?.['vault'], share, Number(count.rows[0]!['n']), mayCreate);
      if (result !== 'ok') return result;
      added = box.length - Number(old?.['bytes'] ?? 0);
      if (maxTotalBytes > 0 && added > 0 && total + added > maxTotalBytes) return 'serverFull';
      await conn.query(
        'INSERT INTO shares (id, vault, rev, box, bytes, allow_check) VALUES (?, ?, ?, ?, ?, ?) ' +
          onConflict('id', 'rev = excluded.rev, box = excluded.box, bytes = excluded.bytes, allow_check = excluded.allow_check'),
        [share.id, share.vault, share.rev, box, box.length, mayCreate ? share.check : Boolean(old!['allow_check'])],
      );
      if (applied.length > 0) {
        await conn.query(`DELETE FROM share_checks WHERE share = ? AND nr IN ${placeholders(1, applied.length)}`, [
          share.id,
          ...applied,
        ]);
      }
      return 'ok';
    });
    if (result === 'ok') this.added(added);
    return result;
  }

  async setCheck(vault: Buffer, id: Buffer, check: boolean) {
    await this.sql.query('UPDATE shares SET allow_check = ? WHERE id = ? AND vault = ?', [check, id, vault]);
  }

  async remove(vault: Buffer, id: Buffer) {
    await this.sql.query('DELETE FROM shares WHERE id = ? AND vault = ?', [id, vault]);
  }
}

// ---------------------------------------------------------------------------

const fail = (code: number, message: string) => new ProtocolError(code, message);

function base64(req: Record<string, unknown>, name: string, max: number, length?: number): string {
  const v = req[name];
  if (
    typeof v !== 'string' ||
    v.length === 0 ||
    !/^[A-Za-z0-9+/]+={0,2}$/.test(v) ||
    (length !== undefined && Buffer.from(v, 'base64').length !== length)
  ) {
    throw fail(ErrorCode.badRequest, `Feld ${name} fehlt oder ist ungültig`);
  }
  if (v.length > max) throw fail(ErrorCode.tooLarge, 'Diese Liste ist zu groß zum Freigeben');
  return v;
}

/** Prüft den Vermerk eines Besuchers; `null` = ungültig. */
export function checkBox(body: string): string | null {
  return body.length > 0 && body.length <= MAX_CHECK_BOX && /^[A-Za-z0-9+/]+={0,2}$/.test(body) ? body : null;
}

/** ID, unter der der Server die Freigabe zu einer ID aus dem Link ablegt. */
export function shareHash(id: Buffer): Buffer {
  return createHash('sha256').update(id).digest();
}

/** Kontobefehle, mit denen Mitglieder ihre Freigaben pflegen. */
export class ShareCommands {
  private readonly shares: ShareStore;
  private readonly accounts: AccountStore;
  private readonly vaultHash: (vault: Buffer) => Buffer;
  private readonly maxTotalBytes: number;

  constructor(
    shares: ShareStore,
    accounts: AccountStore,
    vaultHash: (vault: Buffer) => Buffer,
    maxTotalBytes: number,
  ) {
    this.shares = shares;
    this.accounts = accounts;
    this.vaultHash = vaultHash;
    this.maxTotalBytes = maxTotalBytes;
  }

  async handle(account: Account, req: Record<string, unknown>): Promise<Record<string, unknown>> {
    const vault = this.vaultHash(Buffer.from(base64(req, 'vault', 100, 16), 'base64'));
    const members =
      (await this.accounts.areaMembers(vault)) ?? (await this.accounts.members(vault)).map((m) => m.id);
    if (!members.includes(account.id)) throw fail(ErrorCode.forbidden, 'Kein Zugriff auf diese Listen');
    if (req['op'] === 'shares') {
      const shares = await this.shares.list(vault);
      return { shares: shares.map((s) => ({ ...s, id: s.id.toString('base64') })) };
    }
    if (req['op'] === 'share-remove') {
      // Die ID wie in der Übersicht: Wer aufräumt, kennt den Link nicht unbedingt.
      await this.shares.remove(vault, Buffer.from(base64(req, 'id', 100, 32), 'base64'));
      return {};
    }
    if (req['op'] === 'share-check') {
      if (account.role !== 'parent') throw fail(ErrorCode.forbidden, 'Abhaken erlauben dürfen nur Elternteile');
      await this.shares.setCheck(vault, Buffer.from(base64(req, 'id', 100, 32), 'base64'), req['check'] === true);
      return {};
    }
    const id = shareHash(Buffer.from(base64(req, 'id', 100, 16), 'base64'));
    const applied = req['applied'] ?? [];
    if (!Array.isArray(applied) || applied.length > MAX_CHECKS || !applied.every((n) => Number.isSafeInteger(n))) {
      throw fail(ErrorCode.badRequest, 'Feld applied ist ungültig');
    }
    const share = {
      id,
      vault,
      rev: base64(req, 'rev', 64, 16),
      box: base64(req, 'box', MAX_SHARE_BOX),
      check: req['check'] === true,
    };
    // Aktuell halten dürfen alle, die die Liste sehen, auch Kinderkonten.
    const limits = { mayCreate: account.role === 'parent', maxTotalBytes: this.maxTotalBytes, applied };
    switch (await this.shares.put(share, limits)) {
      case 'denied':
        throw fail(ErrorCode.forbidden, 'Listen freigeben dürfen nur Elternteile');
      case 'full':
        throw fail(ErrorCode.quotaExceeded, `Mehr als ${MAX_SHARES} Freigaben sind nicht möglich`);
      case 'serverFull':
        throw fail(ErrorCode.quotaExceeded, 'Speicherplatz des Servers ist voll');
      case 'ok':
        return {};
    }
  }
}
