import { loadConfig } from '../src/config.ts';
import { Database } from '../src/db.ts';

/**
 * Datenbanken für die Tests. SQLite läuft immer mit, die anderen nur, wenn eine
 * Test-Datenbank angegeben ist:
 *   TEST_DATABASE_URLS="mysql://… postgres://…" npm test
 * Die Testdateien laufen nacheinander, weil sie sich diese Datenbanken teilen.
 */
export const databases = ['sqlite::memory:', ...(process.env['TEST_DATABASE_URLS'] ?? '').split(' ')]
  .filter((url) => url !== '')
  .map((url) => {
    const config = loadConfig({ DATABASE_URL: url }).db;
    return {
      name: { mysql: 'MySQL', postgres: 'PostgreSQL', sqlite: 'SQLite' }[config.type],
      open: async () => {
        const db = new Database(config);
        await db.init(5);
        return db;
      },
    };
  });
