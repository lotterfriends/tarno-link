import { createHash } from 'node:crypto';

import type { Account, AccountStore } from './accounts.ts';
import type { Table } from './db.ts';
import { ErrorCode, ProtocolError } from './protocol.ts';
import type { Dialect, Sql } from './sql.ts';

/**
 * Freigaben: eine Liste, die jeder mit dem Link ohne Konto ansehen kann.
 *
 * Der Link enthält hinter dem `#` einen eigenen Code. Daraus leiten App und
 * Webapp die ID der Freigabe und den Schlüssel ihrer `box` ab; der Code selbst
 * kommt nie zum Server. In der `box` steht eine Kopie dieser einen Liste, die
 * die Geräte der Familie aktuell halten. Mit dem Sync-Code der Familie hat der
 * Link nichts zu tun.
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
}

/** `full`: zu viele Freigaben, `denied`: gehört woandershin oder darf nicht angelegt werden. */
export type PutResult = 'ok' | 'denied' | 'full' | 'serverFull';

export interface PutLimits {
  /** Darf eine neue Freigabe entstehen oder nur eine bestehende geändert werden? */
  mayCreate: boolean;
  /** Belegung des ganzen Servers in Bytes, 0 = unbegrenzt. */
  maxTotalBytes: number;
}

export interface ShareStore {
  get(id: Buffer): Promise<Share | null>;
  list(vault: Buffer): Promise<{ id: Buffer; rev: string }[]>;
  put(share: Share, limits: PutLimits): Promise<PutResult>;
  remove(vault: Buffer, id: Buffer): Promise<void>;
}

/** Freigaben je Vault. */
export const MAX_SHARES = 50;
/** Größte `box`, das reicht für gut tausend Einträge. */
export const MAX_SHARE_BOX = 350_000;

function check(old: Buffer | undefined, share: Share, count: number, mayCreate: boolean): PutResult {
  if (old) return old.equals(share.vault) ? 'ok' : 'denied';
  if (!mayCreate) return 'denied';
  return count >= MAX_SHARES ? 'full' : 'ok';
}

export class MemoryShares implements ShareStore {
  private readonly shares = new Map<string, Share>();

  async get(id: Buffer) {
    return this.shares.get(id.toString('hex')) ?? null;
  }

  async list(vault: Buffer) {
    return [...this.shares.values()].filter((s) => s.vault.equals(vault)).map(({ id, rev }) => ({ id, rev }));
  }

  async put(share: Share, { mayCreate }: PutLimits) {
    const old = await this.get(share.id);
    const result = check(old?.vault, share, (await this.list(share.vault)).length, mayCreate);
    if (result === 'ok') this.shares.set(share.id.toString('hex'), share);
    return result;
  }

  async remove(vault: Buffer, id: Buffer) {
    if ((await this.get(id))?.vault.equals(vault)) this.shares.delete(id.toString('hex'));
  }

  dropVault(vault: Buffer): void {
    for (const [k, s] of this.shares) if (s.vault.equals(vault)) this.shares.delete(k);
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
      'FOREIGN KEY (vault) REFERENCES vaults (id) ON DELETE CASCADE',
    ],
    indexes: { by_vault: 'vault' },
  },
];

export class SqlShares implements ShareStore {
  private readonly sql: Sql;
  private readonly totalBytes: () => Promise<number>;

  constructor(sql: Sql, totalBytes: () => Promise<number>) {
    this.sql = sql;
    this.totalBytes = totalBytes;
  }

  async get(id: Buffer): Promise<Share | null> {
    const { rows } = await this.sql.query('SELECT id, vault, rev, box FROM shares WHERE id = ?', [id]);
    const r = rows[0];
    return r ? { id: r['id'], vault: r['vault'], rev: r['rev'], box: r['box'].toString('base64') } : null;
  }

  async list(vault: Buffer) {
    const { rows } = await this.sql.query('SELECT id, rev FROM shares WHERE vault = ?', [vault]);
    return rows.map((r) => ({ id: r['id'] as Buffer, rev: r['rev'] as string }));
  }

  async put(share: Share, { mayCreate, maxTotalBytes }: PutLimits): Promise<PutResult> {
    const box = Buffer.from(share.box, 'base64');
    const total = maxTotalBytes > 0 ? await this.totalBytes() : 0;
    const { forUpdate, onConflict } = this.sql.dialect;
    return this.sql.transaction(async (conn) => {
      // Sperrt den Vault: Änderungen an seinen Freigaben laufen nacheinander.
      const vault = await conn.query(`SELECT deleted FROM vaults WHERE id = ? ${forUpdate}`, [share.vault]);
      if (!vault.rows[0] || vault.rows[0]['deleted']) return 'denied';
      const old = (await conn.query('SELECT vault, bytes FROM shares WHERE id = ?', [share.id])).rows[0];
      const count = await conn.query('SELECT COUNT(*) AS n FROM shares WHERE vault = ?', [share.vault]);
      const result = check(old?.['vault'], share, Number(count.rows[0]!['n']), mayCreate);
      if (result !== 'ok') return result;
      const added = box.length - Number(old?.['bytes'] ?? 0);
      if (maxTotalBytes > 0 && added > 0 && total + added > maxTotalBytes) return 'serverFull';
      await conn.query(
        'INSERT INTO shares (id, vault, rev, box, bytes) VALUES (?, ?, ?, ?, ?) ' +
          onConflict('id', 'rev = excluded.rev, box = excluded.box, bytes = excluded.bytes'),
        [share.id, share.vault, share.rev, box, box.length],
      );
      return 'ok';
    });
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
      return { shares: shares.map(({ id, rev }) => ({ id: id.toString('base64'), rev })) };
    }
    if (req['op'] === 'share-remove') {
      // Die ID wie in der Übersicht: Wer aufräumt, kennt den Link nicht unbedingt.
      await this.shares.remove(vault, Buffer.from(base64(req, 'id', 100, 32), 'base64'));
      return {};
    }
    const id = shareHash(Buffer.from(base64(req, 'id', 100, 16), 'base64'));
    const share = { id, vault, rev: base64(req, 'rev', 64, 16), box: base64(req, 'box', MAX_SHARE_BOX) };
    // Aktuell halten dürfen alle, die die Liste sehen, auch Kinderkonten.
    const limits = { mayCreate: account.role === 'parent', maxTotalBytes: this.maxTotalBytes };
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
