import { generateServerKey } from './auth.ts';
import { loadConfig } from './config.ts';
import { Database } from './db.ts';
import { installFileLog } from './log.ts';
import { MemoryStore } from './store.ts';
import type { Store } from './store.ts';
import { SyncServer } from './sync-server.ts';
import { ClosedWebApp, DirectoryWebApp, EmbeddedWebApp } from './web-app.ts';
import type { WebApp } from './web-app.ts';
import embeddedWeb from './web-embedded.ts';

// Zuerst, damit auch Fehler in der Konfiguration in der Datei landen.
// Nicht bei `keygen`: Der private Schlüssel gehört nicht in die Logdatei.
const isKeygen = process.argv[2] === 'keygen';
const logFile = process.env['LOG_FILE']?.trim();
if (logFile && !isKeygen) {
  const raw = process.env['LOG_FILE_MAX_BYTES']?.trim();
  const max = raw ? Number(raw) : NaN;
  installFileLog(logFile, Number.isInteger(max) && max >= 0 ? max : undefined);
}
if (!isKeygen) {
  // Vor allem anderen: Bleibt das Log leer, ist der Server gar nicht gestartet
  // oder schreibt an eine andere Stelle.
  console.log(`Server startet: Node ${process.version}, Verzeichnis ${process.cwd()}`);
  process.on('uncaughtExceptionMonitor', (e) => console.error(e));
}

/** `tarno-link-server keygen`: Schlüsselpaar für die optionale Anmeldung. */
function keygen(): void {
  const { privateKey, publicKey } = generateServerKey();
  console.log(
    [
      'Privater Schlüssel – nur für den Server, als Umgebungsvariable setzen:',
      `  SERVER_PRIVATE_KEY=${privateKey}`,
      '',
      'Server-Schlüssel – an die Nutzer weitergeben (in der App eintragen):',
      `  ${publicKey}`,
    ].join('\n'),
  );
}

async function main(): Promise<void> {
  if (isKeygen) return keygen();
  const config = loadConfig();
  let store: Store;
  if (process.env['STORE'] === 'memory') {
    console.warn('STORE=memory: Daten werden nur im Arbeitsspeicher gehalten.');
    store = new MemoryStore();
  } else {
    const db = new Database(config.db);
    await db.init();
    store = db;
  }

  // Web-App: WEB_DIR hat Vorrang vor dem eingebetteten Build,
  // WEB_DIR=off schaltet die Auslieferung ab.
  let web: WebApp | null = null;
  if (config.webDir === 'off') {
    web = null;
  } else if (config.webDir) {
    web = new DirectoryWebApp(config.webDir);
  } else if (embeddedWeb) {
    web = new EmbeddedWebApp(embeddedWeb);
  }
  if (web && !config.newFamilies) web = new ClosedWebApp(web);

  const server = new SyncServer(config, store, web);
  const port = await server.listen();
  console.log(`Tarno-Link-Sync läuft auf ${config.host}:${port} (WebSocket /sync, Status /health)`);
  console.log(web ? `Web-App unter / (${web.source})` : 'Keine Web-App (WEB_DIR nicht gesetzt)');
  if (server.auth) {
    console.log(`Anmeldung aktiv (SERVER_PRIVATE_KEY). Server-Schlüssel für die App: ${server.auth.publicKey}`);
  }
  if (!config.newFamilies) console.log('Neue Familien lassen sich nicht anlegen (NEW_FAMILIES=off)');
  if (config.maxVaults > 0) {
    console.log(`Höchstens ${config.maxVaults} Nutzer (MAX_VAULTS), belegt: ${await store.vaultCount()}`);
  }

  let stopping = false;
  const stop = async (signal: string) => {
    if (stopping) return;
    stopping = true;
    console.log(`${signal} empfangen, beende …`);
    const force = setTimeout(() => process.exit(1), 10_000);
    force.unref();
    await server.close();
    await store.close();
    process.exit(0);
  };
  process.on('SIGINT', () => void stop('SIGINT'));
  process.on('SIGTERM', () => void stop('SIGTERM'));
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
