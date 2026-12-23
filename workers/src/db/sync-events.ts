import type { Env } from '../lib/response';

export type IncomingSyncEvent = {
  eventId: string;
  deviceId: string;
  localUserId: string;
  eventType: string;
  entityId: string;
  payload: Record<string, unknown>;
  createdAt: number;
};

type BatchKvBuffer = {
  settings?: Record<string, string>;
  settingsDirty: boolean;
  sources?: Record<string, unknown>[];
  sourcesDirty: boolean;
  platforms?: Record<string, unknown>[];
  platformsDirty: boolean;
};

export async function appendSyncEvents(
  env: Env,
  userId: number,
  events: IncomingSyncEvent[],
): Promise<{ acceptedEventIds: string[]; cursor: number }> {
  const acceptedEventIds: string[] = [];
  const device = events[0];
  // 同一批次内合并 KV 写入：Cloudflare KV 对同一 key 限制 1 次/秒写入，
  // 逐条 setting.set / custom_source / platform_api 直接 put 会触发 429 导致 500。
  const kvBuffer: BatchKvBuffer = {
    settingsDirty: false,
    sourcesDirty: false,
    platformsDirty: false,
  };
  for (let index = 0; index < events.length;) {
    const event = events[index];
    if (event.eventType === 'favorite.add') {
      // Keep the order around removals and other event types in mixed requests.
      const start = index;
      while (events[index]?.eventType === 'favorite.add') index++;
      const favorites = events.slice(start, index);
      await appendFavoriteBatch(env, userId, favorites);
      acceptedEventIds.push(...favorites.map(item => item.eventId));
      continue;
    }
    index++;
    const result = await env.DB.prepare(
      `INSERT OR IGNORE INTO sync_events
       (user_id, event_id, device_id, local_user_id, event_type, entity_id,
        payload, client_created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
    ).bind(
      userId,
      event.eventId,
      event.deviceId,
      event.localUserId,
      event.eventType,
      event.entityId,
      JSON.stringify(event.payload),
      event.createdAt,
    ).run();
    if ((result.meta?.changes ?? 0) === 1) {
      const sequence = Number(result.meta.last_row_id);
      try {
        await applySyncEvent(env, userId, event, sequence, kvBuffer);
      } catch (error) {
        await env.DB.prepare('DELETE FROM sync_events WHERE user_id = ? AND event_id = ?')
          .bind(userId, event.eventId).run();
        throw error;
      }
      acceptedEventIds.push(event.eventId);
    } else {
      const existing = await env.DB.prepare(
        'SELECT event_id FROM sync_events WHERE user_id = ? AND event_id = ?',
      ).bind(userId, event.eventId).first<{ event_id: string }>();
      if (existing) acceptedEventIds.push(event.eventId);
    }
  }
  await flushBatchKv(env, userId, kvBuffer);
  if (device) {
    await env.DB.prepare(
      `INSERT INTO sync_devices (user_id, device_id, local_user_id, last_seen_at)
       VALUES (?, ?, ?, datetime('now'))
       ON CONFLICT(user_id, device_id) DO UPDATE SET
         local_user_id = excluded.local_user_id,
         last_seen_at = datetime('now')`,
    ).bind(userId, device.deviceId, device.localUserId).run();
  }
  return { acceptedEventIds, cursor: await currentSyncCursor(env, userId) };
}

async function flushBatchKv(
  env: Env,
  userId: number,
  kvBuffer: BatchKvBuffer,
): Promise<void> {
  if (kvBuffer.settingsDirty && kvBuffer.settings) {
    await env.CACHE.put(`sync:settings:${userId}`, JSON.stringify(kvBuffer.settings));
  }
  if (kvBuffer.sourcesDirty && kvBuffer.sources) {
    await env.CACHE.put(`sync:sources:${userId}`, JSON.stringify(kvBuffer.sources));
  }
  if (kvBuffer.platformsDirty && kvBuffer.platforms) {
    await env.CACHE.put(`sync:platforms:${userId}`, JSON.stringify(kvBuffer.platforms));
  }
}

async function appendFavoriteBatch(
  env: Env,
  userId: number,
  events: IncomingSyncEvent[],
): Promise<void> {
  // One transaction for both projections. Check event IDs before inserting the
  // log: retrying a lost response must never resurrect a later removal.
  const unique = new Map<string, IncomingSyncEvent>();
  for (const event of events) {
    if (!unique.has(event.eventId)) unique.set(event.eventId, event);
  }
  // json_each keeps the query and parameter counts constant even at 200 songs.
  const rows = [...unique.values()];
  const data = JSON.stringify(rows);
  const fresh = `NOT EXISTS (SELECT 1 FROM sync_events e
    WHERE e.user_id = ? AND e.event_id = item.value ->> '$.eventId')`;
  await env.DB.batch([
    env.DB.prepare(`INSERT OR IGNORE INTO playlists (id, user_id, name, position)
      VALUES ('love', ?, '我喜欢', 0)`).bind(userId),
    env.DB.prepare(`INSERT OR IGNORE INTO playlist_songs
      (playlist_id, user_id, name, singer, source, songmid, album_name, img,
       interval, hash, metadata, position, playlist_item_id)
      SELECT 'love', ?,
        substr(coalesce(item.value ->> '$.payload.song.name', ''), 1, 256),
        substr(coalesce(item.value ->> '$.payload.song.singer', ''), 1, 256),
        substr(coalesce(item.value ->> '$.payload.song.source', ''), 1, 32),
        substr(coalesce(nullif(item.value ->> '$.payload.song.songmid', ''),
          item.value ->> '$.payload.song.id', item.value ->> '$.entityId'), 1, 256),
        substr(coalesce(item.value ->> '$.payload.song.album', item.value ->> '$.payload.song.albumName', ''), 1, 256),
        substr(coalesce(item.value ->> '$.payload.song.artwork', item.value ->> '$.payload.song.img', ''), 1, 512),
        coalesce(item.value ->> '$.payload.song.duration', 0),
        substr(coalesce(item.value ->> '$.payload.song.hash', ''), 1, 256),
        coalesce(nullif(item.value -> '$.payload.song.meta', 'null'), '{}'),
        (SELECT coalesce(max(position) + 1, 0) FROM playlist_songs
          WHERE playlist_id = 'love' AND user_id = ?) + item.key,
        item.value ->> '$.entityId'
      FROM json_each(?) item WHERE ${fresh} ORDER BY item.key`)
      .bind(userId, userId, data, userId),
    env.DB.prepare(`DELETE FROM sync_tombstones
      WHERE user_id = ? AND entity_type = 'favorite' AND entity_id IN (
        SELECT item.value ->> '$.entityId' FROM json_each(?) item WHERE ${fresh})`)
      .bind(userId, JSON.stringify(rows.map(({ eventId, entityId }) => ({ eventId, entityId }))), userId),
    env.DB.prepare(`INSERT INTO sync_events
      (user_id, event_id, device_id, local_user_id, event_type, entity_id, payload, client_created_at)
      SELECT ?, item.value ->> '$.eventId', item.value ->> '$.deviceId', item.value ->> '$.localUserId',
        'favorite.add', item.value ->> '$.entityId', item.value -> '$.payload', item.value ->> '$.createdAt'
      FROM json_each(?) item WHERE ${fresh} ORDER BY item.key`)
      .bind(userId, data, userId),
  ]);
}

async function applySyncEvent(
  env: Env,
  userId: number,
  event: IncomingSyncEvent,
  sequence: number,
  kvBuffer: BatchKvBuffer,
): Promise<void> {
  if (event.eventType === 'favorite.remove') {
    const song = event.payload.song;
    const songmid = song && typeof song === 'object'
      ? String((song as Record<string, unknown>).songmid || (song as Record<string, unknown>).id || event.entityId)
      : String(event.payload.songmid ?? event.entityId);
    const source = song && typeof song === 'object'
      ? String((song as Record<string, unknown>).source ?? '')
      : String(event.payload.source ?? '');
    await env.DB.prepare(
      "DELETE FROM playlist_songs WHERE playlist_id = 'love' AND user_id = ? AND songmid = ? AND source = ?",
    ).bind(userId, songmid.slice(0, 256), source.slice(0, 32)).run();
    await writeTombstone(env, userId, 'favorite', event.entityId, sequence);
    return;
  }
  if (event.eventType === 'playlist.create') {
    await env.DB.prepare(
      `INSERT OR IGNORE INTO playlists (id, user_id, name, position)
       VALUES (?, ?, ?, COALESCE((SELECT MAX(position) + 1 FROM playlists WHERE user_id = ?), 0))`,
    ).bind(event.entityId, userId, String(event.payload.name ?? event.entityId), userId).run();
    return;
  }
  if (event.eventType === 'playlist.rename') {
    await env.DB.prepare(
      'UPDATE playlists SET name = ?, updated_at = datetime(\'now\') WHERE id = ? AND user_id = ?',
    ).bind(String(event.payload.name ?? event.entityId), event.entityId, userId).run();
    return;
  }
  if (event.eventType === 'playlist.delete') {
    await env.DB.prepare('DELETE FROM playlists WHERE id = ? AND user_id = ?')
      .bind(event.entityId, userId).run();
    await writeTombstone(env, userId, 'playlist', event.entityId, sequence);
    return;
  }
  if (event.eventType === 'playlist_item.add') {
    const playlistId = String(event.payload.playlistId ?? '');
    const song = event.payload.song;
    if (!playlistId || !song || typeof song !== 'object' || Array.isArray(song)) return;
    const s = song as Record<string, unknown>;
    await env.DB.prepare(
      `INSERT OR IGNORE INTO playlist_songs
       (playlist_id, user_id, name, singer, source, songmid, album_name, img,
         interval, hash, metadata, position, playlist_item_id)
       SELECT ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
          COALESCE((SELECT MAX(position) + 1 FROM playlist_songs WHERE playlist_id = ? AND user_id = ?), 0), ?
       WHERE EXISTS (SELECT 1 FROM playlists WHERE id = ? AND user_id = ?)`,
    ).bind(
      playlistId, userId, String(s.name ?? '').slice(0, 256),
      String(s.singer ?? '').slice(0, 256), String(s.source ?? '').slice(0, 32),
      String(s.songmid ?? s.id ?? '').slice(0, 256), String(s.album ?? '').slice(0, 256),
      String(s.artwork ?? '').slice(0, 512), String(s.duration ?? 0),
      String(s.hash ?? '').slice(0, 256), JSON.stringify(s.meta ?? {}),
       playlistId, userId, event.entityId, playlistId, userId,
    ).run();
    return;
  }
  if (event.eventType === 'playlist_item.remove') {
    const playlistId = String(event.payload.playlistId ?? '');
    const itemId = String(event.payload.playlistItemId ?? event.payload.songId ?? '');
    const songmid = String(event.payload.songmid ?? '');
    const source = String(event.payload.source ?? '');
    await env.DB.prepare(
      'DELETE FROM playlist_songs WHERE playlist_id = ? AND user_id = ? AND (playlist_item_id = ? OR (songmid = ? AND source = ?))',
    ).bind(playlistId, userId, itemId, songmid, source).run();
    return;
  }
  if (event.eventType === 'playlist_item.move') {
    const playlistId = String(event.payload.playlistId ?? '');
    const itemId = String(event.payload.playlistItemId ?? event.payload.songId ?? '');
    const source = String(event.payload.source ?? '');
    const position = Number(event.payload.index);
    if (!playlistId || !Number.isInteger(position) || position < 0) return;
    const item = await env.DB.prepare(
      `SELECT id FROM playlist_songs
       WHERE playlist_id = ? AND user_id = ? AND (playlist_item_id = ? OR (songmid = ? AND source = ?))
       ORDER BY position LIMIT 1`,
    ).bind(playlistId, userId, itemId, itemId, source).first<{ id: number }>();
    if (!item) return;
    await env.DB.prepare(
      `UPDATE playlist_songs SET position = position + 1
       WHERE playlist_id = ? AND user_id = ? AND position >= ? AND id != ?`,
    ).bind(playlistId, userId, position, item.id).run();
    await env.DB.prepare(
      'UPDATE playlist_songs SET position = ? WHERE id = ? AND user_id = ?',
    ).bind(position, item.id, userId).run();
    return;
  }
  if (event.eventType === 'rating.set') {
    const rating = Number(event.payload.rating);
    if (!Number.isInteger(rating) || rating < 0 || rating > 5) return;
    await env.DB.prepare(
      `INSERT INTO sync_ratings (user_id, song_id, rating, server_sequence)
       VALUES (?, ?, ?, ?)
       ON CONFLICT(user_id, song_id) DO UPDATE SET
         rating = excluded.rating,
         server_sequence = excluded.server_sequence,
         updated_at = datetime('now')`,
    ).bind(userId, event.entityId, rating, sequence).run();
    return;
  }
  if (event.eventType === 'rating.remove') {
    await env.DB.prepare(
      'DELETE FROM sync_ratings WHERE user_id = ? AND song_id = ?',
    ).bind(userId, event.entityId).run();
    return;
  }
  if (event.eventType === 'setting.set') {
    kvBuffer.settings ??= await readEventState(env, `sync:settings:${userId}`);
    kvBuffer.settings[event.entityId] = String(event.payload.value ?? '');
    kvBuffer.settingsDirty = true;
    return;
  }
  if (event.eventType === 'custom_source.upsert') {
    kvBuffer.sources ??= await readEventArray(env, `sync:sources:${userId}`);
    const source = event.payload.source;
    if (!source || typeof source !== 'object' || Array.isArray(source)) return;
    kvBuffer.sources = kvBuffer.sources.filter((item) => item?.id !== event.entityId);
    kvBuffer.sources.push(source as Record<string, unknown>);
    kvBuffer.sourcesDirty = true;
    return;
  }
  if (event.eventType === 'custom_source.remove') {
    kvBuffer.sources ??= await readEventArray(env, `sync:sources:${userId}`);
    kvBuffer.sources = kvBuffer.sources.filter((item) => item?.id !== event.entityId);
    kvBuffer.sourcesDirty = true;
    return;
  }
  if (event.eventType === 'platform_api.upsert') {
    kvBuffer.platforms ??= await readEventArray(env, `sync:platforms:${userId}`);
    const api = event.payload.api as Record<string, unknown> | undefined;
    if (!api || typeof api !== 'object' || Array.isArray(api)) return;
    const record = {
      api,
      importedAt: String(event.payload.importedAt ?? ''),
      source: event.payload.source === 'link' ? 'link' : 'file',
      ...(typeof event.payload.url === 'string' ? { url: event.payload.url } : {}),
      ...(typeof event.payload.importUrl === 'string' ? { importUrl: event.payload.importUrl } : {}),
      ...(typeof event.payload.origin === 'string' ? { origin: event.payload.origin } : {}),
    };
    kvBuffer.platforms = kvBuffer.platforms.filter((item) => platformIdOf(item) !== event.entityId);
    kvBuffer.platforms.push(record);
    kvBuffer.platformsDirty = true;
    return;
  }
  if (event.eventType === 'platform_api.remove') {
    kvBuffer.platforms ??= await readEventArray(env, `sync:platforms:${userId}`);
    kvBuffer.platforms = kvBuffer.platforms.filter((item) => platformIdOf(item) !== event.entityId);
    kvBuffer.platformsDirty = true;
  }
}

/** 从 KV 里的一条平台记录中取平台标识；结构不对时返回空串。 */
function platformIdOf(item: Record<string, unknown>): string {
  const api = item?.api;
  if (!api || typeof api !== 'object' || Array.isArray(api)) return '';
  const platform = (api as Record<string, unknown>).platform;
  return typeof platform === 'string' ? platform : '';
}

export async function readEventState(env: Env, key: string): Promise<Record<string, string>> {
  try {
    const raw = await env.CACHE.get(key);
    const parsed = raw ? JSON.parse(raw) : {};
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : {};
  } catch (_) {
    return {};
  }
}

export async function readEventArray(env: Env, key: string): Promise<Record<string, unknown>[]> {
  try {
    const raw = await env.CACHE.get(key);
    const parsed = raw ? JSON.parse(raw) : [];
    return Array.isArray(parsed) ? parsed.filter((item) => item && typeof item === 'object') : [];
  } catch (_) {
    return [];
  }
}

async function writeTombstone(
  env: Env,
  userId: number,
  entityType: string,
  entityId: string,
  sequence: number,
): Promise<void> {
  await env.DB.prepare(
    `INSERT INTO sync_tombstones (user_id, entity_type, entity_id, server_sequence)
     VALUES (?, ?, ?, ?)
     ON CONFLICT(user_id, entity_type, entity_id) DO UPDATE SET
       server_sequence = excluded.server_sequence,
       created_at = datetime('now')`,
  ).bind(userId, entityType, entityId, sequence).run();
}

export async function pullSyncEvents(
  env: Env,
  userId: number,
  cursor: number,
  limit = 200,
): Promise<{ cursor: number; events: Record<string, unknown>[]; hasMore: boolean }> {
  const rows = await env.DB.prepare(
    `SELECT id, event_id, device_id, local_user_id, event_type, entity_id,
            payload, client_created_at, created_at
       FROM sync_events
      WHERE user_id = ? AND id > ?
      ORDER BY id ASC
      LIMIT ?`,
  ).bind(userId, cursor, limit + 1).all<Record<string, unknown>>();
  const records = rows.results ?? [];
  const hasMore = records.length > limit;
  const visible = records.slice(0, limit).map((row) => {
    let payload: Record<string, unknown> = {};
    try {
      const parsed = JSON.parse(String(row.payload ?? '{}'));
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) payload = parsed;
    } catch {}
    return {
      serverSequence: Number(row.id),
      eventId: row.event_id,
      deviceId: row.device_id,
      localUserId: row.local_user_id,
      eventType: row.event_type,
      entityId: row.entity_id,
      payload,
      createdAt: Number(row.client_created_at),
      serverCreatedAt: row.created_at,
    };
  });
  const nextCursor = visible.length === 0 ? cursor : Number(visible[visible.length - 1].serverSequence);
  return { cursor: nextCursor, events: visible, hasMore };
}

export async function currentSyncCursor(env: Env, userId: number): Promise<number> {
  const row = await env.DB.prepare(
    'SELECT COALESCE(MAX(id), 0) AS cursor FROM sync_events WHERE user_id = ?',
  ).bind(userId).first<{ cursor: number }>();
  return Number(row?.cursor ?? 0);
}
