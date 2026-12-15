import { env } from 'cloudflare:test';
import { expect, it } from 'vitest';
import schema from '../src/db/schema.sql?raw';
import { appendSyncEvents, pullSyncEvents } from '../src/db/sync-events';

it('commits favorite rows and events together and safely retries a full D1 batch', async () => {
  const statements = schema.replace(/--.*$/gm, '').split(';').map(s => s.trim()).filter(Boolean);
  await env.DB.batch(statements.map(sql => env.DB.prepare(sql)));
  await env.DB.prepare("INSERT INTO users (id, username, password_hash) VALUES (7, 'test', 'test')").run();
  const events = Array.from({ length: 200 }, (_, i) => ({
    eventId: `evt-${i}`, entityId: `track:${i}`, deviceId: 'phone', localUserId: 'user',
    eventType: 'favorite.add', createdAt: 1000 + i,
    payload: { song: { id: String(i), source: 'music', name: `歌 ${i}`, meta: { title: `曲 ${i}` } } },
  }));
  const count = () => env.DB.prepare("SELECT COUNT(*) AS n FROM playlist_songs WHERE user_id = 7 AND playlist_id = 'love'").first('n');
  // Fail the log write after the playlist insert, then retry the same IDs.
  await env.DB.prepare(`CREATE TRIGGER fail_log BEFORE INSERT ON sync_events
    WHEN NEW.event_id = 'evt-150' BEGIN SELECT RAISE(ABORT, 'test rollback'); END`).run();
  await expect(appendSyncEvents(env, 7, events)).rejects.toThrow();
  expect(await count()).toBe(0);
  expect((await pullSyncEvents(env, 7, 0)).events).toHaveLength(0);
  await env.DB.prepare('DROP TRIGGER fail_log').run();
  const result = await appendSyncEvents(env, 7, events);
  expect(result.acceptedEventIds).toEqual(events.map(e => e.eventId));
  expect(await appendSyncEvents(env, 7, events)).toEqual(result);
  expect(await count()).toBe(200);
  const page = await pullSyncEvents(env, 7, 0);
  expect(page.events.map(e => e.payload)).toEqual(events.map(e => e.payload));
  expect(page.hasMore).toBe(false);
  const first = events[0];
  const remove = { ...first, eventId: 'remove', eventType: 'favorite.remove' };
  await appendSyncEvents(env, 7, [remove, first, first]);
  expect(await count()).toBe(199);
  await appendSyncEvents(env, 7, [{ ...first, eventId: 'restore' }]);
  expect(await count()).toBe(200);
  expect(await env.DB.prepare('SELECT COUNT(*) FROM sync_tombstones').first('COUNT(*)')).toBe(0);
});
