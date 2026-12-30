import { SqlAccounts, accountTables } from './accounts.ts';
import type { DbConfig } from './config.ts';
import type { SyncRecord, StoredRecord } from './protocol.ts';
import { SqlShares, shareTables } from './shares.ts';
import { openSql, placeholders } from './sql.ts';
import type { Conn, Dialect, Sql } from './sql.ts';
import { applyQuota, newEpoch, serverFull } from './store.ts';
import type { Head, Quota, Store } from './store.ts';

/** Eine Tabelle: Spalten und Bedingungen, dazu Indizes als Name → Spalten. */
export interface Table {
  name: string;
  columns: string[];
  indexes?: Record<string, string>;
}

const vaultTables = (d: Dialect): Table[] => [
  {
    name: 'vaults',
    columns: [
      `id ${d.bytes(32)} NOT NULL PRIMARY KEY`,
      `seq ${d.big} NOT NULL DEFAULT 0`,
      `epoch ${d.big} NOT NULL DEFAULT 0`,
      'deleted BOOLEAN NOT NULL DEFAULT FALSE',
      `records ${d.big} NOT NULL DEFAULT 0`,
      `bytes ${d.big} NOT NULL DEFAULT 0`,
      `created_at ${d.time}`,
      `active_at ${d.time}`,
    ],
    indexes: { by_active: 'active_at' },
  },
  {
    name: 'records',
    columns: [
      `vault ${d.bytes(32)} NOT NULL`,
      `rkey ${d.bytes(16)} NOT NULL`,
      `seq ${d.big} NOT NULL`,
      `data ${d.blob} NOT NULL`,
      'PRIMARY KEY (vault, rkey)',
      'FOREIGN KEY (vault) REFERENCES vaults (id) ON DELETE CASCADE',
    ],
    indexes: { by_seq: 'vault, seq' },
  },
];

function schema(d: Dialect): string[] {
  return [...vaultTables(d), ...accountTables(d), ...shareTables(d)].flatMap(({ name, columns, indexes = {} }) => {
    const list = Object.entries(indexes);
    const inline = d.inlineIndexes ? list.map(([index, on]) => `KEY ${index} (${on})`) : [];
    return [
      `CREATE TABLE IF NOT EXISTS ${name} (${[...columns, ...inline].join(', ')}) ${d.table}`,
      ...(d.inlineIndexes
        ? []
        : list.map(([index, on]) => `CREATE INDEX IF NOT EXISTS ${name}_${index} ON ${name} (${on})`)),
    ];
  });
}

/** Bereiche von Konten und Eltern sind keine eigenen Familien. */
const NO_AREA =
  'NOT EXISTS (SELECT 1 FROM personal_vaults p WHERE p.vault = vaults.id) ' +
  'AND NOT EXISTS (SELECT 1 FROM parent_vaults p WHERE p.vault = vaults.id)';
const COUNT_VAULTS = `SELECT COUNT(*) AS n FROM vaults WHERE seq > 0 AND deleted = FALSE AND ${NO_AREA}`;

/** So lange gilt die zwischengespeicherte Gesamtbelegung des Servers. */
const TOTAL_TTL_MS = 10_000;
/** Vaults pro Lösch-Durchgang beim Ablauf. */
const EXPIRE_BATCH = 500;

/** Zeilen pro Anweisung: Die Datenbanken begrenzen die Zahl der Platzhalter. */
const CHUNK = 1000;

function* chunks<T>(list: T[]): Generator<T[]> {
  for (let i = 0; i < list.length; i += CHUNK) yield list.slice(i, i + CHUNK);
}

/** Speicher in MySQL, PostgreSQL oder SQLite. */
export class Database implements Store {
  readonly accounts: SqlAccounts;
  readonly shares: SqlShares;
  private readonly config: DbConfig;
  private readonly sql: Sql;
  /** Gesamtbelegung aller Vaults; zwischen zwei Abfragen fortgeschrieben. */
  private total: { bytes: number; at: number } | null = null;
  /**
   * Zuwachs der Pushes, die das Kontingent schon geprüft, aber noch nicht
   * verbucht haben. Er zählt zur Gesamtbelegung, sonst könnten gleichzeitige
   * Pushes in verschiedene Vaults das Gesamt-Kontingent gemeinsam überschreiten.
   */
  private reserved = 0;
  /**
   * Erste Pushes neuer Vaults laufen nacheinander, damit gleichzeitige das
   * Limit `maxVaults` nicht gemeinsam überschreiten.
   */
  private firstPush: Promise<void> = Promise.resolve();

  constructor(config: DbConfig) {
    this.config = config;
    this.sql = openSql(config);
    this.accounts = new SqlAccounts(this.sql, (vault) => this.touch(vault));
    this.shares = new SqlShares(
      this.sql,
      () => this.totalBytes(),
      (bytes) => {
        if (this.total) this.total.bytes += bytes;
      },
    );
  }

  /** Wartet auf die Datenbank (z. B. beim Start im Container) und legt das Schema an. */
  async init(retries = 30): Promise<void> {
    for (let attempt = 1; ; attempt++) {
      try {
        for (const sql of schema(this.sql.dialect)) await this.sql.query(sql);
        return;
      } catch (e) {
        if (this.sql.isRejected(e)) {
          const { host, port, user, database } = this.config;
          throw new Error(
            `Die Datenbank lehnt die Anmeldung ab: ${(e as Error).message}\n` +
              `Verwendet: Host „${host}“, Port ${port}, Benutzer „${user}“, Datenbank „${database}“`,
          );
        }
        if (attempt >= retries) throw e;
        console.warn(`Datenbank nicht erreichbar (${(e as Error).message}), neuer Versuch …`);
        await new Promise((r) => setTimeout(r, 1000));
      }
    }
  }

  /** Gesamtbelegung aller Vaults samt Freigaben, höchstens [TOTAL_TTL_MS] alt. */
  private async totalBytes(): Promise<number> {
    const now = Date.now();
    if (!this.total || now - this.total.at > TOTAL_TTL_MS) {
      const { rows } = await this.sql.query(
        'SELECT (SELECT COALESCE(SUM(bytes), 0) FROM vaults) + (SELECT COALESCE(SUM(bytes), 0) FROM shares) AS b',
      );
      this.total = { bytes: Number(rows[0]!['b']), at: now };
    }
    return this.total.bytes;
  }

  async ping(): Promise<void> {
    await this.sql.query('SELECT 1');
  }

  async head(vault: Buffer): Promise<Head> {
    const { rows } = await this.sql.query(
      'SELECT seq, deleted, epoch FROM vaults WHERE id = ?',
      [vault],
    );
    if (!rows.length) return { seq: 0, deleted: false, epoch: 0 };
    const row = rows[0]!;
    return { seq: Number(row['seq']), deleted: Boolean(row['deleted']), epoch: Number(row['epoch']) };
  }

  /** Datensätze mit seq > [after], aufsteigend, höchstens [limit]. */
  async changesSince(vault: Buffer, after: number, limit: number): Promise<StoredRecord[]> {
    const { rows } = await this.sql.query(
      'SELECT seq, rkey, data FROM records WHERE vault = ? AND seq > ? ORDER BY seq LIMIT ?',
      [vault, after, limit],
    );
    return rows.map((r) => ({
      seq: Number(r['seq']),
      key: r['rkey'] as Buffer,
      data: r['data'] as Buffer,
    }));
  }

  /**
   * Speichert [records] und vergibt fortlaufende Sequenznummern.
   * Gibt die erste vergebene Nummer zurück, `null` wenn der Vault gelöscht ist.
   */
  async put(vault: Buffer, records: SyncRecord[], quota: Quota): Promise<number | null> {
    const { now, forUpdate, onConflict } = this.sql.dialect;
    let reserve = 0;
    let unlock: (() => void) | undefined;
    try {
      if (quota.maxVaults > 0 && (await this.head(vault)).seq === 0) {
        const prev = this.firstPush;
        this.firstPush = new Promise((resolve) => (unlock = resolve));
        await prev;
      }
      const fetchedTotal = quota.maxTotalBytes > 0 ? await this.totalBytes() : 0;
      const result = await this.sql.transaction(async (conn) => {
        await conn.query(`INSERT INTO vaults (id, epoch) VALUES (?, ?) ${onConflict('id', 'epoch = vaults.epoch')}`, [
          vault,
          newEpoch(),
        ]);
        const { rows } = await conn.query(
          `SELECT seq, deleted, records, bytes FROM vaults WHERE id = ? ${forUpdate}`,
          [vault],
        );
        const head = rows[0]!;
        if (head['deleted']) return null;
        if (quota.maxVaults > 0 && Number(head['seq']) === 0) {
          // Erst hier gelesen: Der vorige erste Push ist dann schon verbucht.
          const { rows: count } = await conn.query(COUNT_VAULTS);
          if (Number(count[0]!['n']) >= quota.maxVaults) throw serverFull();
        }
        const existing = await this.sizes(conn, vault, records);
        // Prüfen und Reservieren ohne await dazwischen, ebenso unten Verbuchen
        // und Freigeben: So zählt jeder Zuwachs genau einmal.
        const total = (this.total?.bytes ?? fetchedTotal) + this.reserved;
        const before = Number(head['bytes']);
        const usage = applyQuota({ records: Number(head['records']), bytes: before }, existing, records, quota, total);
        reserve = Math.max(0, usage.bytes - before);
        this.reserved += reserve;
        const first = Number(head['seq']) + 1;
        await conn.query(`UPDATE vaults SET seq = ?, records = ?, bytes = ?, active_at = ${now} WHERE id = ?`, [
          first + records.length - 1,
          usage.records,
          usage.bytes,
          vault,
        ]);
        // Kommt ein Schlüssel mehrfach vor, zählt der letzte: PostgreSQL lehnt
        // zwei Änderungen derselben Zeile in einer Anweisung ab.
        const latest = new Map(records.map((r, i) => [r.key.toString('hex'), [vault, r.key, first + i, r.data]]));
        for (const rows of chunks([...latest.values()])) {
          await conn.query(
            `INSERT INTO records (vault, rkey, seq, data) VALUES ${placeholders(rows.length, 4)} ` +
              onConflict('vault, rkey', 'seq = excluded.seq, data = excluded.data'),
            rows.flat(),
          );
        }
        return { first, added: usage.bytes - before };
      });
      if (result && this.total) this.total.bytes += result.added;
      return result && result.first;
    } finally {
      this.reserved -= reserve;
      unlock?.();
    }
  }

  /** Größe der schon gespeicherten Datensätze mit den Schlüsseln von [records]. */
  private async sizes(conn: Conn, vault: Buffer, records: SyncRecord[]): Promise<Map<string, number>> {
    const sizes = new Map<string, number>();
    for (const part of chunks(records)) {
      const { rows } = await conn.query(
        `SELECT rkey, LENGTH(data) AS len FROM records WHERE vault = ? AND rkey IN ${placeholders(1, part.length)}`,
        [vault, ...part.map((r) => r.key)],
      );
      for (const r of rows) sizes.set((r['rkey'] as Buffer).toString('hex'), Number(r['len']));
    }
    return sizes;
  }

  /**
   * Löscht alle Daten des Vaults. Der Eintrag selbst bleibt als „gelöscht“
   * markiert, damit Geräte, die gerade offline sind, beim nächsten Verbinden
   * davon erfahren (der Code ist danach nicht mehr verwendbar).
   */
  async deleteVault(vault: Buffer): Promise<void> {
    const { now, onConflict } = this.sql.dialect;
    await this.sql.transaction(async (conn) => {
      // Erst die Zeile des Vaults, wie überall: So sperren sich zwei nie gegenseitig.
      await conn.query(
        'INSERT INTO vaults (id, deleted, epoch) VALUES (?, TRUE, ?) ' +
          onConflict('id', `deleted = TRUE, records = 0, bytes = 0, active_at = ${now}`),
        [vault, newEpoch()],
      );
      await conn.query('DELETE FROM records WHERE vault = ?', [vault]);
      await conn.query('DELETE FROM shares WHERE vault = ?', [vault]);
    });
  }

  async touch(vault: Buffer): Promise<void> {
    const { now, ago, onConflict } = this.sql.dialect;
    // Fehlt der Vault, wird er angelegt. `active_at` höchstens einmal pro
    // Stunde schreiben, sonst kostet jedes HELLO eine Änderung.
    const active = `CASE WHEN vaults.active_at < ${ago} THEN ${now} ELSE vaults.active_at END`;
    await this.sql.query(
      `INSERT INTO vaults (id, epoch) VALUES (?, ?) ${onConflict('id', `active_at = ${active}`)}`,
      [vault, newEpoch(), 3600],
    );
  }

  async vaultCount(): Promise<number> {
    const { rows } = await this.sql.query(COUNT_VAULTS);
    return Number(rows[0]!['n']);
  }

  async expire(before: Date, keep?: (vault: Buffer) => boolean): Promise<number> {
    const { ago, forUpdate } = this.sql.dialect;
    // Mit der Uhr der Datenbank rechnen, sie hat `active_at` auch gesetzt.
    const age = Math.round((Date.now() - before.getTime()) / 1000);
    let removed = 0;
    for (;;) {
      const { rows } = await this.sql.query(
        `SELECT id FROM vaults WHERE active_at < ${ago} AND ${NO_AREA} LIMIT ${EXPIRE_BATCH}`,
        [age],
      );
      let hits = 0;
      for (const { id } of rows) {
        if (keep?.(id as Buffer)) continue;
        // Einzeln und erneut geprüft: Ein Gerät kann sich inzwischen gemeldet haben.
        await this.sql.transaction(async (conn) => {
          const { rows: hit } = await conn.query(
            `SELECT id FROM vaults WHERE id = ? AND active_at < ${ago} ${forUpdate}`,
            [id, age],
          );
          if (!hit.length) return;
          await conn.query('DELETE FROM records WHERE vault = ?', [id]);
          await conn.query('DELETE FROM vaults WHERE id = ?', [id]);
          hits++;
        });
      }
      removed += hits;
      // Wurde nichts gelöscht, käme beim nächsten Mal derselbe Stapel.
      if (rows.length < EXPIRE_BATCH || hits === 0) break;
    }
    if (removed) this.total = null;
    return removed;
  }

  async close(): Promise<void> {
    await this.sql.close();
  }
}
