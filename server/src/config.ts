import { DEFAULT_TRUSTED_PROXIES, TrustedProxies } from './limits.ts';

export interface DbConfig {
  type: 'mysql' | 'postgres' | 'sqlite';
  /** `DATABASE_URL`, leer wenn nicht gesetzt. */
  url: string;
  /** Nur SQLite: Pfad der Datei. */
  file: string;
  host: string;
  port: number;
  user: string;
  password: string;
  database: string;
  connectionLimit: number;
}

export interface Config {
  host: string;
  port: number;
  db: DbConfig;
  /** Verzeichnis eines Flutter-Web-Builds; leer = eingebetteter Build, `off` = keine Web-App. */
  webDir: string;
  /** Maximale Größe eines verschlüsselten Datensatzes in Bytes. */
  maxRecordBytes: number;
  maxRecordsPerPush: number;
  /** Maximale Größe einer WebSocket-Nachricht in Bytes. */
  maxMessageBytes: number;
  /** Maximale Anzahl gleichzeitiger Verbindungen pro Vault (0 = unbegrenzt). */
  maxConnectionsPerVault: number;
  /** Erlaubte Nachrichten pro Sekunde und Verbindung (Mittelwert, Burst = 10×; 0 = unbegrenzt). */
  messagesPerSecond: number;
  /** Gleichzeitige Verbindungen insgesamt (0 = unbegrenzt). */
  maxConnections: number;
  /** Gleichzeitige Verbindungen pro Client-IP bzw. IPv6-/64 (0 = unbegrenzt). */
  maxConnectionsPerIp: number;
  /** Neue Verbindungen pro Client-IP und Minute (0 = unbegrenzt). */
  connectsPerIpPerMinute: number;
  /** Hochgeladene Bytes pro Client-IP und Minute (0 = unbegrenzt). */
  uploadBytesPerIpPerMinute: number;
  /** Header mit der Client-IP hinter einem Reverse-Proxy; leer = Socket-Adresse. */
  clientIpHeader: string;
  /** Nur von diesen Adressen (IPs/CIDR) wird [clientIpHeader] geglaubt. */
  trustedProxies: string[];
  /** Ohne HELLO innerhalb dieser Zeit wird die Verbindung getrennt. */
  helloTimeoutMs: number;
  /** Kontingent pro Vault (0 = unbegrenzt). */
  maxVaultRecords: number;
  maxVaultBytes: number;
  /** Belegung aller Vaults zusammen in Bytes (0 = unbegrenzt). */
  maxTotalBytes: number;
  /** Höchstzahl an Vaults mit Daten, also Nutzern (0 = unbegrenzt). */
  maxVaults: number;
  /** `false`: Niemand kann eine neue Familie anlegen, Einladungen gelten weiter. */
  newFamilies: boolean;
  /**
   * Privater Schlüssel des Servers (siehe auth.ts); leer = keine Anmeldung
   * nötig. Ist er gesetzt, müssen Apps den zugehörigen Server-Schlüssel kennen.
   */
  serverPrivateKey: string;
  /**
   * SHA-256-Fingerabdrücke der Signatur der Android-App (`AB:CD:…`). Nur für
   * diese App funktionieren Passkeys außerhalb des Browsers.
   */
  androidFingerprints: string[];
  /** Vaults (auch gelöschte), die so viele Tage niemand benutzt hat, werden entfernt (0 = nie). */
  vaultTtlDays: number;
  /** Ungelesene Sendedaten pro Verbindung; darüber wird die Verbindung getrennt. */
  maxSendBufferBytes: number;
  /** So lange darf ein Client beim Nachholen nichts lesen, bevor er getrennt wird. */
  sendStallTimeoutMs: number;
}

function int(env: NodeJS.ProcessEnv, name: string, fallback: number): number {
  const raw = env[name];
  if (raw === undefined || raw === '') return fallback;
  const v = Number(raw);
  if (!Number.isInteger(v) || v < 0) throw new Error(`${name} muss eine ganze Zahl sein`);
  return v;
}

function onOff(env: NodeJS.ProcessEnv, name: string, fallback: boolean): boolean {
  const raw = (env[name] ?? '').trim().toLowerCase();
  if (raw === '') return fallback;
  if (['on', 'true', '1'].includes(raw)) return true;
  if (['off', 'false', '0'].includes(raw)) return false;
  throw new Error(`${name} muss on oder off sein`);
}

function proxyList(env: NodeJS.ProcessEnv, name: string, fallback: string[]): string[] {
  const raw = env[name];
  if (raw === undefined || raw.trim() === '') return fallback;
  const entries = raw.split(',').map((e) => e.trim()).filter((e) => e !== '');
  new TrustedProxies(entries); // früh scheitern statt erst beim ersten Verbindungsaufbau
  return entries;
}

function fingerprints(env: NodeJS.ProcessEnv, name: string): string[] {
  const entries = (env[name] ?? '').split(',').map((e) => e.trim().toUpperCase()).filter((e) => e !== '');
  for (const e of entries) {
    if (!/^([0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(e)) throw new Error(`${name}: ungültiger Fingerabdruck „${e}“`);
  }
  return entries;
}

const DB_SCHEMES: Record<string, DbConfig['type']> = {
  'mysql:': 'mysql',
  'postgres:': 'postgres',
  'postgresql:': 'postgres',
  'sqlite:': 'sqlite',
};

function dbConfig(env: NodeJS.ProcessEnv): DbConfig {
  const url = (env['DATABASE_URL'] ?? '').trim();
  const type = url ? DB_SCHEMES[url.slice(0, url.indexOf(':') + 1)] : (env['DB_TYPE'] ?? '').trim() || 'mysql';
  if (type !== 'mysql' && type !== 'postgres' && type !== 'sqlite') {
    throw new Error(
      url
        ? 'DATABASE_URL muss mit mysql://, postgres:// oder sqlite: beginnen'
        : 'DB_TYPE muss mysql, postgres oder sqlite sein',
    );
  }
  const defaultPort = type === 'postgres' ? 5432 : 3306;
  // Beim Einfügen in Plesk rutscht leicht ein Leerzeichen mit, und Plesk zeigt
  // den Host samt Port an: 10.0.0.5:3306. Ein gesetztes DB_PORT geht vor.
  const [, host, port] = /^([^:]+):(\d+)$/.exec((env['DB_HOST'] ?? '').trim()) ?? [];
  const db: DbConfig = {
    type,
    url,
    file: (env['DB_FILE'] ?? '').trim() || 'tarno-link.db',
    host: host ?? ((env['DB_HOST'] ?? '').trim() || 'localhost'),
    port: int(env, 'DB_PORT', port ? Number(port) : defaultPort),
    user: (env['DB_USER'] ?? '').trim() || 'tarnolink',
    password: env['DB_PASSWORD'] ?? '',
    database: (env['DB_NAME'] ?? '').trim() || 'tarnolink',
    connectionLimit: int(env, 'DB_CONNECTION_LIMIT', 10),
  };
  if (!url) return db;
  // sqlite:data/tarno.db, sqlite:///srv/tarno.db
  if (type === 'sqlite') return { ...db, file: url.slice('sqlite:'.length).replace(/^\/\//, '') || db.file };
  const u = new URL(url);
  return {
    ...db,
    host: u.hostname,
    port: u.port ? Number(u.port) : defaultPort,
    user: decodeURIComponent(u.username),
    password: decodeURIComponent(u.password),
    database: u.pathname.replace(/^\//, '') || db.database,
  };
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  return {
    host: env['HOST'] ?? '0.0.0.0',
    port: int(env, 'PORT', 8080),
    db: dbConfig(env),
    webDir: env['WEB_DIR'] ?? '',
    maxRecordBytes: int(env, 'MAX_RECORD_BYTES', 48 * 1024),
    maxRecordsPerPush: int(env, 'MAX_RECORDS_PER_PUSH', 1000),
    maxMessageBytes: int(env, 'MAX_MESSAGE_BYTES', 4 * 1024 * 1024),
    maxConnectionsPerVault: int(env, 'MAX_CONNECTIONS_PER_VAULT', 0),
    messagesPerSecond: int(env, 'MESSAGES_PER_SECOND', 20),
    maxConnections: int(env, 'MAX_CONNECTIONS', 5000),
    maxConnectionsPerIp: int(env, 'MAX_CONNECTIONS_PER_IP', 60),
    connectsPerIpPerMinute: int(env, 'CONNECTS_PER_IP_PER_MINUTE', 90),
    uploadBytesPerIpPerMinute: int(env, 'UPLOAD_BYTES_PER_IP_PER_MINUTE', 10 * 1024 * 1024),
    clientIpHeader: (env['CLIENT_IP_HEADER'] ?? '').trim().toLowerCase(),
    trustedProxies: proxyList(env, 'TRUSTED_PROXIES', DEFAULT_TRUSTED_PROXIES),
    helloTimeoutMs: int(env, 'HELLO_TIMEOUT_MS', 10_000),
    maxVaultRecords: int(env, 'MAX_VAULT_RECORDS', 100_000),
    maxVaultBytes: int(env, 'MAX_VAULT_BYTES', 64 * 1024 * 1024),
    maxTotalBytes: int(env, 'MAX_TOTAL_BYTES', 10 * 1024 * 1024 * 1024),
    maxVaults: int(env, 'MAX_VAULTS', 0),
    newFamilies: onOff(env, 'NEW_FAMILIES', true),
    serverPrivateKey: (env['SERVER_PRIVATE_KEY'] ?? '').trim(),
    androidFingerprints: fingerprints(env, 'ANDROID_FINGERPRINTS'),
    vaultTtlDays: int(env, 'VAULT_TTL_DAYS', 365),
    maxSendBufferBytes: int(env, 'MAX_SEND_BUFFER_BYTES', 4 * 1024 * 1024),
    sendStallTimeoutMs: int(env, 'SEND_STALL_TIMEOUT_MS', 30_000),
  };
}
