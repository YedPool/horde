// Tests of the harness-neutral core (home, store, collector, command line) with a fake reader of the
// tests' own. Run: node --test fleet-metrics/test/core.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { openStore, SCHEMA_VERSION } from '../store.mjs';
import { runCollect } from '../collect.mjs';
import { resolveHome } from '../home.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const CLI = path.join(here, '..', 'cli.mjs');

// A reader of the tests' own: a file is lines of {"id","at"}, each one a request.
const READER_SRC = `
import fs from 'node:fs';
import path from 'node:path';
export default {
  id: 'fake',
  roots: (o) => [o.projects],
  listFiles: (root) => fs.readdirSync(root).filter((n) => n.endsWith('.log')).map((n) => path.join(root, n)),
  consume({ path: file, lines }) {
    if (file.includes('poison')) throw new Error('cannot be bound');
    const rows = [];
    for (const l of lines) {
      let o; try { o = JSON.parse(l); } catch { continue; }
      rows.push({ at: o.at, request_id: o.id, session_id: path.basename(file, '.log'), orc: 'T', rank: 'unknown', model: 'm', family: 'opus',
        input: 1, output: 1, cache_read: 0, cache_write_5m: 0, cache_write_1h: 0, context_tokens: 1, cost_usd: 0.5 });
    }
    return { tokens_requests: rows };
  },
  inspectTail({ path: file }) {
    if (!file.includes('stuck')) return null;
    return { session_id: 'stuck', agent_id: null, orc: 'T', last_is_hit: true, last_at: Date.now() - 600000,
      hits: [{ hit_uuid: 'h1', at: Date.now() - 600000, limit_type: 'five_hour', resets_at: null, resumed_at: null }] };
  },
};
`;

function rig() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'fleet-meter-core-'));
  const agents = path.join(dir, 'agents');
  fs.mkdirSync(path.join(agents, 'fake', 'metrics'), { recursive: true });
  fs.writeFileSync(path.join(agents, 'fake', 'metrics', 'reader.mjs'), READER_SRC);
  const projects = path.join(dir, 'projects');
  fs.mkdirSync(projects);
  const home = path.join(dir, 'home');
  const cli = (verb, ...more) => spawnSync(process.execPath, [CLI, verb, '--agents', agents, '--projects', projects, ...more],
    { env: { PATH: process.env.PATH, SystemRoot: process.env.SystemRoot, HORDE_HOME: home }, encoding: 'utf8' });
  return { dir, agents, projects, home, cli, done: () => fs.rmSync(dir, { recursive: true, force: true }) };
}
const line = (id, at) => JSON.stringify({ id, at }) + '\n';

test('HORDE_HOME unset or empty: one sentence on stderr, exit 2, and nothing is written', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'fleet-meter-nohome-'));
  for (const val of [undefined, '', '   ']) {
    const env = { PATH: process.env.PATH, SystemRoot: process.env.SystemRoot, USERPROFILE: dir, HOME: dir };
    if (val !== undefined) env.HORDE_HOME = val;
    const r = spawnSync(process.execPath, [CLI, 'status'], { env, cwd: dir, encoding: 'utf8' });
    assert.equal(r.status, 2, 'value ' + JSON.stringify(val));
    assert.match(r.stderr, /HORDE_HOME is not set/);
    assert.equal(r.stderr.trim().split('\n').length, 1);
    assert.equal(r.stdout, '');
  }
  assert.deepEqual(fs.readdirSync(dir), [], 'no file or folder was made, not even under the profile folder');
  fs.rmSync(dir, { recursive: true, force: true });
});

test('a relative HORDE_HOME is refused too', () => {
  assert.equal(resolveHome({ HORDE_HOME: 'relative/dir' }).ok, false);
  assert.equal(resolveHome({ HORDE_HOME: path.resolve('x') }).ok, true);
});

test('HORDE_HOME unset: the home pointer names the home; a bad pointer is exit 2 naming the file', () => {
  const r = rig();
  const profile = path.join(r.dir, 'profile');
  fs.mkdirSync(profile);
  fs.mkdirSync(r.home);
  const pointer = path.join(profile, '.horde-home.json');
  fs.writeFileSync(pointer, JSON.stringify({ v: 1, hordeHome: r.home }));
  const env = { PATH: process.env.PATH, SystemRoot: process.env.SystemRoot, USERPROFILE: profile };
  const run = () => spawnSync(process.execPath, [CLI, 'collect', '--agents', r.agents, '--projects', r.projects], { env, encoding: 'utf8' });
  const ok = run();
  assert.equal(ok.status, 0, ok.stderr);
  assert.ok(fs.existsSync(path.join(r.home, 'metrics', 'fleet.sqlite')), 'the database is in the pointer home');
  fs.writeFileSync(pointer, '{"v":2,"hordeHome":"x"}');
  const bad = run();
  assert.equal(bad.status, 2);
  assert.ok(bad.stderr.includes(pointer), bad.stderr);
  r.done();
});

test('the schema is versioned, strict, WAL, and every metric row carries its source', () => {
  const r = rig();
  const s = openStore(r.home);
  assert.equal(s.db.prepare('PRAGMA user_version').get().user_version, SCHEMA_VERSION);
  assert.equal(s.db.prepare('PRAGMA journal_mode').get().journal_mode, 'wal');
  assert.equal(s.db.prepare('PRAGMA busy_timeout').get().timeout, 5000);
  for (const t of s.db.prepare("SELECT name, sql FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'").all()) {
    assert.match(t.sql, /STRICT/, t.name);
    assert.match(t.name, /^(tokens_[a-z]+|mail_[a-z]+|meter_offsets|meter_state)$/);
    if (t.name.startsWith('tokens_')) assert.match(t.sql, /source TEXT NOT NULL CHECK \(source = 'tokens'\)/, t.name);
  }
  // A row under the wrong source is refused by the database itself.
  assert.throws(() => s.db.exec("INSERT INTO tokens_turns (source, at, session_id, turn_uuid, trigger) VALUES ('other', 1, 's', 'u', 'founder')"));
  s.close();
  // Opening again is a no-op, not a second migration.
  const again = openStore(r.home);
  assert.equal(again.db.prepare('PRAGMA user_version').get().user_version, SCHEMA_VERSION);
  again.close();
  r.done();
});

test('a database from a newer version is refused, not damaged', () => {
  const r = rig();
  const s = openStore(r.home);
  s.db.exec('PRAGMA user_version = 99');
  s.close();
  assert.throws(() => openStore(r.home), /newer than this program/);
  r.done();
});

test('collector: partial line left, then consumed; rerun idempotent; shrink re-read', async () => {
  const r = rig();
  const reader = (await import('node:url')).pathToFileURL(path.join(r.agents, 'fake', 'metrics', 'reader.mjs')).href;
  const fake = (await import(reader)).default;
  const s = openStore(r.home);
  const run = () => runCollect({ store: s, opts: { projects: r.projects }, readers: [fake] });
  const n = () => s.db.prepare('SELECT COUNT(*) AS n FROM tokens_requests').get().n;
  const file = path.join(r.projects, 's1.log');

  fs.writeFileSync(file, line('a', 1) + '{"id":"b","at"');
  const p1 = await run();
  assert.equal(n(), 1);
  assert.equal(p1.bytes, Buffer.byteLength(line('a', 1)));
  fs.writeFileSync(file, line('a', 1) + line('b', 2));
  await run();
  assert.equal(n(), 2);

  const again = await run();
  assert.equal(again.bytes, 0);
  assert.equal(n(), 2);

  fs.writeFileSync(file, line('c', 3));
  const shrunk = await run();
  assert.equal(shrunk.bytes, Buffer.byteLength(line('c', 3)));
  assert.equal(n(), 3);
  s.close();
  r.done();
});

test('command line: collect then status against a temp home', () => {
  const r = rig();
  fs.writeFileSync(path.join(r.projects, 's1.log'), line('a', Date.now()) + line('b', Date.now()));
  const c = r.cli('collect');
  assert.equal(c.status, 0, c.stderr);
  assert.match(c.stdout, /^collect: files=1 skipped_old=0 new_bytes=\d+ rows: tokens_requests=2 tokens_turns=0 tokens_agents=0 tokens_limits=0 tokens_usage=0 ms=\d+/);
  const st = r.cli('status');
  assert.equal(st.status, 0, st.stderr);
  assert.match(st.stdout, /tokens_requests: 2 rows, newest 20/);
  assert.match(st.stdout, /database: .*fleet\.sqlite/);
  assert.match(st.stdout, /data age: /);
  assert.ok(fs.existsSync(path.join(r.home, 'metrics', 'fleet.sqlite')));
  const bad = r.cli('nonsense');
  assert.equal(bad.status, 1);
  r.done();
});

test('status --json: no database answers exists false and makes none; with rows it gives the newest row (T-0588)', () => {
  const r = rig();
  const none = r.cli('status', '--json');
  assert.equal(none.status, 0, none.stderr);
  assert.deepEqual(JSON.parse(none.stdout), { exists: false });
  assert.ok(!fs.existsSync(path.join(r.home, 'metrics')), 'a status read made no database folder');
  const t = Date.now() - 3600000;
  fs.writeFileSync(path.join(r.projects, 's1.log'), line('a', t) + line('b', t - 5000));
  assert.equal(r.cli('collect').status, 0);
  const st = r.cli('status', '--json');
  assert.equal(st.status, 0, st.stderr);
  assert.equal(st.stdout.trim().split(String.fromCharCode(10)).length, 1, 'one line');
  const j = JSON.parse(st.stdout);
  assert.equal(j.exists, true);
  assert.equal(j.rows, 2);
  assert.equal(j.newest, t);
  r.done();
});

test('status --json newest ignores tokens_limits: the 2-minute limit watch writes it, and must not hide a dead collect (T-0588)', () => {
  const r = rig();
  const t = Date.now() - 49 * 3600000;
  fs.writeFileSync(path.join(r.projects, 's1.log'), line('a', t));
  assert.equal(r.cli('collect').status, 0);
  const s = openStore(r.home);
  s.apply({ tokens_limits: [{ at: Date.now() - 60000, session_id: 's', orc: 'T', hit_uuid: 'h9', limit_type: 'five_hour', resets_at: null }] }, null);
  s.close();
  const j = JSON.parse(r.cli('status', '--json').stdout);
  assert.equal(j.newest, t, 'the newest row is the collector row, not the fresher limit hit');
  r.done();
});

test('collect writes a heartbeat on every run, even one that finds nothing new; status --json gives it as lastCollectAt (T-0588)', () => {
  const r = rig();
  const t = Date.now() - 5 * 3600000;
  fs.writeFileSync(path.join(r.projects, 's1.log'), line('a', t));
  const before = Date.now();
  assert.equal(r.cli('collect').status, 0);
  let j = JSON.parse(r.cli('status', '--json').stdout);
  assert.equal(j.newest, t, 'an idle fleet: the newest row is 5 h old');
  assert.ok(j.lastCollectAt >= before - 1000 && j.lastCollectAt <= Date.now() + 1000, 'but the heartbeat is now');
  const s = openStore(r.home);
  s.setState('collect_last_run_at', new Date(Date.now() - 3 * 3600000).toISOString());
  s.close();
  j = JSON.parse(r.cli('status', '--json').stdout);
  assert.ok(j.lastCollectAt < Date.now() - 2.9 * 3600000, 'a stale heartbeat reads as stale (rows alone do not freshen it)');
  assert.equal(r.cli('collect').status, 0, 'a second collect finds nothing new');
  j = JSON.parse(r.cli('status', '--json').stdout);
  assert.ok(j.lastCollectAt > Date.now() - 60000, 'and still refreshes the heartbeat');
  r.done();
});

test('status --json on an old database with no heartbeat: lastCollectAt is null (T-0588)', () => {
  const r = rig();
  const s = openStore(r.home);
  s.close();
  const j = JSON.parse(r.cli('status', '--json').stdout);
  assert.equal(j.lastCollectAt, null);
  r.done();
});

test('an alert is recorded once: a second markAlerted changes nothing and says so', () => {
  const r = rig();
  const s = openStore(r.home);
  s.apply({ tokens_limits: [{ at: 1, session_id: 's', orc: 'T', hit_uuid: 'h1', limit_type: 'five_hour', resets_at: null }] }, null);
  assert.equal(s.markAlerted('h1', 1000, true), true);
  assert.equal(s.markAlerted('h1', 2000, false), false);
  const row = s.limitByHit('h1');
  assert.equal(row.alerted_at, 1000);
  assert.equal(row.alerted_silently, 1);
  // Upserting the same hit again (as every watch run does) keeps both.
  s.apply({ tokens_limits: [{ at: 1, session_id: 's', orc: 'T', hit_uuid: 'h1', limit_type: 'five_hour', resets_at: null }] }, null);
  assert.equal(s.limitByHit('h1').alerted_at, 1000);
  s.close();
  r.done();
});

test('command line: a file that cannot be read is named, the rest is collected, and the exit is 1', () => {
  const r = rig();
  fs.writeFileSync(path.join(r.projects, 'poison.log'), line('p', Date.now()));
  fs.writeFileSync(path.join(r.projects, 'good.log'), line('g', Date.now() - 5000));
  const c = r.cli('collect');
  assert.equal(c.status, 1);
  assert.match(c.stdout, /tokens_requests=1 .* skipped=0 errors=1/);
  assert.match(c.stderr, /could not read .*poison.log: cannot be bound/);
  r.done();
});

test('command line: a watch whose message could not be delivered exits 1 and says so', () => {
  const r = rig();
  fs.writeFileSync(path.join(r.projects, 'stuck.log'), line('s', Date.now()));
  const w = r.cli('watch-limits'); // no --horde-script: there is no way to tell anyone
  assert.equal(w.status, 1);
  assert.match(w.stdout, /failed=1/);
  assert.match(w.stderr, /could not tell the master session/);
  r.done();
});
