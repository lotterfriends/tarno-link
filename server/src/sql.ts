import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import type { DatabaseSync, SQLInputValue } from 'node:sqlite';
import mysql from 'mysql2/promise';
import type { ResultSetHeader, RowDataPacket } from 'mysql2/promise';
import pg from 'pg';

import type { DbConfig } from './config.ts';

export type Row = Record<string, any>;

export interface Conn {
  /** Platzhalter sind in allen Datenbanken `?`. */
  query(sql: string, params?: unknown[]): Promise<{ rows: Row[]; affected: number }>;
}

/**
 * Was sich zwischen den Datenbanken unterscheidet. Alles andere ist SQL, das
 * MySQL, PostgreSQL und SQLite gleich verstehen.
 */
export interface Dialect {
  /** Spaltentypen für das Schema. */
  serial: string;
  big: string;
  bytes(n: number): string;
  blob: string;
  /** Für mehr als 64 KB. */
  largeBlob: string;
  /** Text aus ASCII-Zeichen, Groß- und Kleinschreibung zählt. */
  ascii(n: number): string;
  text(n: number): string;
  /** Zeitpunkt, voreingestellt auf jetzt. */
  time: string;
  /** Anhang für `CREATE TABLE`. */
  table: string;
  /** Legt MySQL im `CREATE TABLE` an, die anderen brauchen eine eigene Anweisung. */
  inlineIndexes: boolean;

  now: string;
  /** Vor `?` Sekunden. */
  ago: string;
  /** Sperrt gelesene Zeilen bis zum Ende der Transaktion. */
  forUpdate: string;
  /** `INSERT …`-Anhang; die neuen Werte heißen `excluded.<spalte>`. */
  onConflict(key: string, set: string): string;
}

export interface Sql extends Conn {
  readonly dialect: Dialect;
  transaction<T>(action: (conn: Conn) => Promise<T>): Promise<T>;
  /** Lehnt die Datenbank die Zugangsdaten ab? Dann hilft kein neuer Versuch. */
  isRejected(e: unknown): boolean;
  /** Ist [e] ein Verstoß gegen einen eindeutigen Schlüssel? */
  isDuplicate(e: unknown): boolean;
  close(): Promise<void>;
}

export function openSql(config: DbConfig): Sql {
  switch (config.type) {
    case 'mysql':
      return new MySql(config);
    case 'postgres':
      return new Postgres(config);
    case 'sqlite':
      return new Sqlite(config.file);
  }
}

const codeOf = (e: unknown) => String((e as { code?: unknown }).code);

/** `(?, ?), (?, ?)` */
export function placeholders(rows: number, columns: number): string {
  const row = `(${Array(columns).fill('?').join(', ')})`;
  return Array(rows).fill(row).join(', ');
}

// ---------------------------------------------------------------------------

class MySql implements Sql {
  readonly dialect: Dialect = {
    serial: 'BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY',
    big: 'BIGINT UNSIGNED',
    bytes: (n) => `BINARY(${n})`,
    blob: 'BLOB',
    largeBlob: 'MEDIUMBLOB',
    ascii: (n) => `VARCHAR(${n}) CHARACTER SET ascii COLLATE ascii_bin`,
    text: (n) => `VARCHAR(${n}) CHARACTER SET utf8mb4`,
    time: 'TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP',
    table: 'ENGINE=InnoDB',
    inlineIndexes: true,
    now: 'NOW()',
    ago: 'NOW() - INTERVAL ? SECOND',
    forUpdate: 'FOR UPDATE',
    onConflict: (_, set) => `AS excluded ON DUPLICATE KEY UPDATE ${set}`,
  };
  private readonly pool: mysql.Pool;

  constructor(config: DbConfig) {
    this.pool = mysql.createPool({
      host: config.host,
      port: config.port,
      user: config.user,
      password: config.password,
      database: config.database,
      connectionLimit: config.connectionLimit,
      supportBigNumbers: true,
      bigNumberStrings: false,
      enableKeepAlive: true,
      // Ohne TLS holt sich der Client für die Anmeldung den Schlüssel des
      // Servers. mysql2 lehnt das sonst ab, und MySQL 8 lässt niemanden herein,
      // bis das Passwort dort im Zwischenspeicher steht.
      allowPublicKeyRetrieval: true,
    });
  }

  private async on(conn: mysql.Pool | mysql.PoolConnection, sql: string, params: unknown[] = []) {
    const [r] = await conn.query<RowDataPacket[] | ResultSetHeader>(sql, params);
    return Array.isArray(r) ? { rows: r, affected: 0 } : { rows: [], affected: r.affectedRows };
  }

  query(sql: string, params?: unknown[]) {
    return this.on(this.pool, sql, params);
  }

  async transaction<T>(action: (conn: Conn) => Promise<T>): Promise<T> {
    const conn = await this.pool.getConnection();
    try {
      await conn.beginTransaction();
      const result = await action({ query: (sql, params) => this.on(conn, sql, params) });
      await conn.commit();
      return result;
    } catch (e) {
      await conn.rollback().catch(() => {});
      throw e;
    } finally {
      conn.release();
    }
  }

  isDuplicate(e: unknown) {
    return codeOf(e) === 'ER_DUP_ENTRY';
  }

  isRejected(e: unknown) {
    return ['ER_ACCESS_DENIED_ERROR', 'ER_DBACCESS_DENIED_ERROR', 'ER_BAD_DB_ERROR'].includes(codeOf(e));
  }

  close() {
    return this.pool.end();
  }
}

// ---------------------------------------------------------------------------

const ON_CONFLICT: Dialect['onConflict'] = (key, set) => `ON CONFLICT (${key}) DO UPDATE SET ${set}`;

class Postgres implements Sql {
  readonly dialect: Dialect = {
    serial: 'BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY',
    big: 'BIGINT',
    bytes: () => 'BYTEA',
    blob: 'BYTEA',
    largeBlob: 'BYTEA',
    ascii: (n) => `VARCHAR(${n}) COLLATE "C"`,
    text: (n) => `VARCHAR(${n})`,
    time: 'TIMESTAMPTZ NOT NULL DEFAULT now()',
    table: '',
    inlineIndexes: false,
    now: 'now()',
    ago: "now() - ? * INTERVAL '1 second'",
    forUpdate: 'FOR UPDATE',
    onConflict: ON_CONFLICT,
  };
  private readonly pool: pg.Pool;

  constructor(config: DbConfig) {
    this.pool = new pg.Pool({
      // Die URL kann mehr enthalten, zum Beispiel `?sslmode=require`.
      ...(config.url
        ? { connectionString: config.url }
        : {
            host: config.host,
            port: config.port,
            user: config.user,
            password: config.password,
            database: config.database,
          }),
      max: config.connectionLimit,
      keepAlive: true,
    });
    // Ohne Empfänger beendet eine abgerissene ruhende Verbindung den Server.
    this.pool.on('error', (e) => console.warn(`Datenbankverbindung getrennt: ${e.message}`));
  }

  private async on(conn: pg.Pool | pg.PoolClient, sql: string, params: unknown[] = []) {
    let n = 0;
    const r = await conn.query(sql.replace(/\?/g, () => `$${++n}`), params);
    return { rows: r.rows as Row[], affected: r.rowCount ?? 0 };
  }

  query(sql: string, params?: unknown[]) {
    return this.on(this.pool, sql, params);
  }

  async transaction<T>(action: (conn: Conn) => Promise<T>): Promise<T> {
    const conn = await this.pool.connect();
    // Reißt die Verbindung ab, scheitert die laufende Abfrage; das genügt.
    const ignore = () => {};
    conn.on('error', ignore);
    let broken = false;
    try {
      await conn.query('BEGIN');
      const result = await action({ query: (sql, params) => this.on(conn, sql, params) });
      await conn.query('COMMIT');
      return result;
    } catch (e) {
      await conn.query('ROLLBACK').catch(() => (broken = true));
      throw e;
    } finally {
      conn.off('error', ignore);
      conn.release(broken);
    }
  }

  isDuplicate(e: unknown) {
    return codeOf(e) === '23505';
  }

  isRejected(e: unknown) {
    // Falsches Passwort, Benutzer nicht zugelassen, Datenbank fehlt
    return ['28P01', '28000', '3D000'].includes(codeOf(e));
  }

  close() {
    return this.pool.end();
  }
}

// ---------------------------------------------------------------------------

/** Eine Datei, eine Verbindung: Abfragen und Transaktionen laufen nacheinander. */
class Sqlite implements Sql {
  readonly dialect: Dialect = {
    serial: 'INTEGER PRIMARY KEY AUTOINCREMENT',
    big: 'INTEGER',
    bytes: () => 'BLOB',
    blob: 'BLOB',
    largeBlob: 'BLOB',
    ascii: () => 'TEXT',
    text: () => 'TEXT',
    time: 'INTEGER NOT NULL DEFAULT (unixepoch())',
    table: '',
    inlineIndexes: false,
    now: 'unixepoch()',
    ago: 'unixepoch() - ?',
    forUpdate: '',
    onConflict: ON_CONFLICT,
  };
  private readonly db: DatabaseSync;
  private queue: Promise<unknown> = Promise.resolve();

  constructor(file: string) {
    if (file !== ':memory:') mkdirSync(dirname(file), { recursive: true });
    // Erst hier geladen: Ältere Node-Versionen kennen das Modul nicht.
    const { DatabaseSync } = process.getBuiltinModule('node:sqlite');
    this.db = new DatabaseSync(file, { timeout: 5000, enableForeignKeyConstraints: true });
    this.db.exec('PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL');
  }

  private run(sql: string, params: unknown[] = []) {
    const stmt = this.db.prepare(sql);
    const values = params as SQLInputValue[];
    if (stmt.columns().length === 0) return { rows: [], affected: Number(stmt.run(...values).changes) };
    const rows = stmt.all(...values) as Row[];
    for (const row of rows) {
      for (const [k, v] of Object.entries(row)) {
        if (v instanceof Uint8Array) row[k] = Buffer.from(v.buffer, v.byteOffset, v.byteLength);
      }
    }
    return { rows, affected: 0 };
  }

  private next<T>(action: () => T | Promise<T>): Promise<T> {
    const result = this.queue.then(action);
    this.queue = result.catch(() => {});
    return result;
  }

  query(sql: string, params?: unknown[]) {
    return this.next(() => this.run(sql, params));
  }

  /** [action] darf nur über `conn` abfragen, sonst wartet sie auf sich selbst. */
  transaction<T>(action: (conn: Conn) => Promise<T>): Promise<T> {
    return this.next(async () => {
      this.db.exec('BEGIN IMMEDIATE');
      try {
        const result = await action({ query: async (sql, params) => this.run(sql, params) });
        this.db.exec('COMMIT');
        return result;
      } catch (e) {
        if (this.db.isTransaction) this.db.exec('ROLLBACK');
        throw e;
      }
    });
  }

  isDuplicate(e: unknown) {
    // SQLITE_CONSTRAINT_PRIMARYKEY, SQLITE_CONSTRAINT_UNIQUE
    return [1555, 2067].includes((e as { errcode?: number }).errcode ?? 0);
  }

  isRejected() {
    return false;
  }

  async close() {
    await this.next(() => this.db.close());
  }
}
