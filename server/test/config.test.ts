import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadConfig } from '../src/config.ts';

const address = (env: NodeJS.ProcessEnv) => {
  const { host, port } = loadConfig(env).db;
  return [host, port];
};

test('NEW_FAMILIES', () => {
  const value = (v?: string) => loadConfig({ NEW_FAMILIES: v }).newFamilies;
  assert.deepEqual([value(), value(''), value('on'), value(' OFF '), value('false')], [true, true, true, false, false]);
  assert.throws(() => value('nein'), /NEW_FAMILIES/);
});

test('DB_HOST mit und ohne Port', () => {
  assert.deepEqual(address({}), ['localhost', 3306]);
  assert.deepEqual(address({ DB_HOST: '10.0.0.5' }), ['10.0.0.5', 3306]);
  assert.deepEqual(address({ DB_HOST: ' 10.0.0.5:3307 ' }), ['10.0.0.5', 3307]);
  assert.deepEqual(address({ DB_HOST: 'db.example.org:5433', DB_TYPE: 'postgres' }), ['db.example.org', 5433]);
  assert.deepEqual(address({ DB_HOST: '10.0.0.5:3306', DB_PORT: '3308' }), ['10.0.0.5', 3308]);
  assert.deepEqual(address({ DB_HOST: '::1' }), ['::1', 3306]);
});
