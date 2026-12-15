import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { test } from 'node:test';

const admin = { username: 'admin', password: crypto.randomUUID() };

async function start(directory, allowRegistration = false) {
  const child = spawn(process.execPath, ['dist/server.mjs'], {
    stdio: ['ignore', 'pipe', 'inherit'],
    env: {
      ...process.env, HOST: '127.0.0.1', PORT: '0', DATA_DIR: directory,
      ADMIN_USERNAME: admin.username, ADMIN_PASSWORD: admin.password,
      ALLOW_REGISTRATION: String(allowRegistration),
    },
  });
  const lines = createInterface({ input: child.stdout });
  const timer = setTimeout(() => child.kill(), 15_000);
  for await (const line of lines) {
    const port = /listening on 127\.0\.0\.1:(\d+)$/.exec(line)?.[1];
    if (!port) continue;
    clearTimeout(timer);
    return {
      async request(path, { token, body, status = 200 } = {}) {
        const res = await fetch(`http://127.0.0.1:${port}/api/${path}`, {
          method: body ? 'POST' : 'GET',
          headers: {
            'Content-Type': 'application/json',
            ...(token ? { Authorization: `Bearer ${token}` } : {}),
          },
          body: JSON.stringify(body),
        });
        const json = await res.json();
        assert.equal(res.status, status, `${path}: ${res.status} ${json.error ?? ''}`);
        return json;
      },
      async stop() {
        if (child.exitCode !== null || child.signalCode !== null) return;
        const exited = once(child, 'exit');
        child.kill();
        await exited;
      },
    };
  }
  clearTimeout(timer);
  throw new Error('Server exited before listening');
}

test('first upload preserves 3,601 favorites across retries, restart and a one-song tail', async t => {
  const directory = mkdtempSync(join(tmpdir(), 'koyze-favorites-'));
  let instance = await start(directory);
  t.after(async () => {
    await instance.stop();
    rmSync(directory, { recursive: true, force: true });
  });
  const { token } = await instance.request('user/login', { body: admin });
  const events = Array.from({ length: 3601 }, (_, i) => ({
    eventType: 'favorite.add', eventId: `add-${i}`, entityId: `test:kw:${i}`,
    localUserId: 'local', createdAt: Date.now(),
    payload: { song: { id: `${i}`, songmid: i % 2 ? '' : null, source: 'test', name: `歌曲 ${i}`, meta: { i } } },
  }));
  const push = batch => instance.request('sync/push', { token, body: { deviceId: 'phone', events: batch } });
  for (let i = 0; i < events.length; i += 180) {
    const batch = events.slice(i, i + 180);
    const result = await push(batch);
    assert.deepEqual(result.acceptedEventIds, batch.map(event => event.eventId));
    if (i === 900) {
      await instance.stop();
      instance = await start(directory);
      assert.deepEqual(await push(batch), result);
    }
  }
  const status = await instance.request('sync/account-status', { token });
  assert.equal(status.favoriteCount, events.length);
  assert.equal(status.eventCount, events.length);
  const { playlists } = await instance.request('sync/snapshot', { token });
  const songs = playlists.find(list => list.id === 'love').songs;
  assert.deepEqual(songs.map(song => song.id), events.map(event => event.payload.song.id));
  assert.deepEqual(songs.map(song => song.meta.i), events.map((_, i) => i));
  const removed = { ...events[1], eventId: 'remove-1', eventType: 'favorite.remove' };
  await push([removed, ...events.slice(0, 180)]);
  assert.equal((await instance.request('sync/account-status', { token })).favoriteCount, events.length - 1);
});

test('self-hosted API persists accounts, event cursor and snapshots over a restart', async t => {
  const directory = mkdtempSync(join(tmpdir(), 'koyze-sync-'));
  let instance;
  t.after(async () => {
    await instance?.stop();
    rmSync(directory, { recursive: true, force: true });
  });
  instance = await start(directory);
  const { request } = instance;
  assert.equal((await request('health')).status, 'ok');
  const { token } = await request('user/login', { body: admin });
  assert.equal((await request('user/auth/verify', { token })).valid, true);
  const account = { username: 'listener', password: crypto.randomUUID() };
  await request('user/register', { body: account, status: 403 });
  await request('admin/users', { token, body: account });
  const events = [
    ['favorite.add', 'one', { song: { name: '歌曲', songmid: '1', source: 'test' } }],
    ['setting.set', 'audio_quality', { value: 'high' }],
    ['rating.set', 'one', { rating: 5 }],
    ['platform_api.upsert', 'demo', { api: { platform: 'demo' }, source: 'link', url: 'https://example.org/source' }],
  ].map(([eventType, entityId, payload], i) => ({
    eventType, entityId, payload, localUserId: 'local', eventId: `event-${i}`, createdAt: Date.now(),
  }));
  const body = { deviceId: 'phone', events };
  const pushed = await request('sync/push', { token, body });
  assert.deepEqual(pushed.acceptedEventIds, events.map(event => event.eventId));
  assert.deepEqual(await request('sync/push', { token, body }), pushed);
  await instance.stop();
  instance = await start(directory, true);
  const second = instance.request;
  const { token: desktop } = await second('user/login', { body: admin });
  const pulled = await second('sync/pull?cursor=0', { token: desktop });
  assert.equal(pulled.cursor, pushed.cursor);
  assert.equal(pulled.events.length, events.length);
  const snapshot = await second('sync/snapshot', { token });
  assert.equal(snapshot.playlists[0].songs[0].name, '歌曲');
  assert.equal(snapshot.settings.audio_quality, 'high');
  assert.equal(snapshot.ratings.one, 5);
  assert.equal(snapshot.platforms[0].url, 'https://example.org/source');
  const { token: other } = await second('user/login', { body: account });
  assert.equal((await second('sync/account-status', { token: other })).eventCount, 0);
  const { revision } = await second('user/sync/state', { token: other });
  const operationId = crypto.randomUUID();
  const songs = [{ songmid: '1', source: 'test', name: 'Local playlist song' }];
  await second('user/sync/stage', {
    token: other, body: { operationId, id: 'list', name: 'Playlist', reset: true, songs },
  });
  const commit = await second('user/sync/commit', {
    token: other, body: { operationId, baseRevision: revision, manifest: [{ id: 'list', count: 1 }] },
  });
  assert.equal(commit.revision, revision + 1);
  const restored = await second('sync/snapshot', { token: other });
  assert.equal(restored.playlists[0].songs[0].name, songs[0].name);
  await second('user/register', { body: { ...account, username: 'new-user' } });
});
