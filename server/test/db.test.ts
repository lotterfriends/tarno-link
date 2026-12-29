import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

import { loadConfig } from '../src/config.ts';
import { Database } from '../src/db.ts';
import { databases } from './databases.ts';

const quota = { maxRecords: 0, maxBytes: 0, maxTotalBytes: 0, maxVaults: 0 };
const vault = (n: number) => Buffer.alloc(32, n);

test('Datenbank aus der Umgebung', () => {
  const db = (env: NodeJS.ProcessEnv) => loadConfig(env).db;
  assert.equal(db({}).type, 'mysql');
  assert.equal(db({}).port, 3306);
  assert.equal(db({ DB_TYPE: 'postgres' }).port, 5432);
  assert.equal(db({ DB_TYPE: 'sqlite', DB_FILE: '../x.db' }).file, '../x.db');
  assert.equal(db({ DATABASE_URL: 'sqlite:data/x.db' }).file, 'data/x.db');
  assert.equal(db({ DATABASE_URL: 'sqlite:///srv/x.db' }).file, '/srv/x.db');
  const url = db({ DATABASE_URL: 'postgresql://u:p%40@h/d' });
  assert.deepEqual([url.type, url.host, url.port, url.user, url.password, url.database], ['postgres', 'h', 5432, 'u', 'p@', 'd']);
  assert.throws(() => db({ DB_TYPE: 'oracle' }), /DB_TYPE/);
  assert.throws(() => db({ DATABASE_URL: 'oracle://x' }), /DATABASE_URL/);
});

test('SQLite: Daten überstehen einen Neustart, der Ordner wird angelegt', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'tarno-'));
  try {
    const config = loadConfig({ DB_TYPE: 'sqlite', DB_FILE: join(dir, 'neu', 'tarno.db') }).db;
    for (const expected of [0, 1]) {
      const db = new Database(config);
      await db.init();
      assert.equal((await db.head(vault(1))).seq, expected);
      if (!expected) await db.put(vault(1), [{ key: Buffer.alloc(16, 1), data: Buffer.from('a') }], quota);
      await db.close();
    }
  } finally {
    await rm(dir, { recursive: true });
  }
});

for (const { name, open } of databases) {
  test(`${name}: derselbe Schlüssel zweimal in einem PUSH, dann viele auf einmal`, async () => {
    const db = await open();
    try {
      const v = Buffer.from(crypto.getRandomValues(new Uint8Array(32)));
      const key = Buffer.alloc(16, 7);
      assert.equal(await db.put(v, [{ key, data: Buffer.from('alt') }, { key, data: Buffer.from('neu') }], quota), 1);
      assert.deepEqual(await db.changesSince(v, 0, 10), [{ seq: 2, key, data: Buffer.from('neu') }]);
      const many = Array.from({ length: 2500 }, (_, i) => {
        const key = Buffer.alloc(16);
        key.writeUInt32BE(i);
        return { key, data: Buffer.from([i & 255]) };
      });
      // Gleichzeitig, auch in anderen Vaults: Jeder bekommt seine eigenen Nummern.
      const w = Buffer.from(crypto.getRandomValues(new Uint8Array(32)));
      const [a, b, c] = await Promise.all([db.put(v, many, quota), db.put(v, many, quota), db.put(w, many, quota)]);
      assert.deepEqual([a, b].sort((x, y) => x! - y!), [3, 2503]);
      assert.equal(c, 1);
      assert.equal((await db.head(v)).seq, 5002);
      assert.equal((await db.changesSince(v, 0, 9999)).length, 2501);
    } finally {
      await db.close();
    }
  });
}
