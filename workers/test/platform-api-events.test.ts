import { describe, expect, it } from 'vitest';
import { validSyncEventPayload } from '../src/routes/user/sync-events';
import { appendSyncEvents, readEventArray } from '../src/db/sync-events';
import type { Env } from '../src/lib/response';

// 平台事件的 payload 校验：一条坏配置被放行就会写进 KV，再被所有设备拉走。
// 所以这里既测「好配置能过」，也测「缺 platform / 不是对象的都过不去」。

describe('platform api event payloads', () => {
  const api = { platform: 'migu', name: '咪咕', calls: [] };

  it('preserves the original update address when compacting platform events', async () => {
    const state = new Map<string, string>();
    const env = {
      DB: { prepare: () => ({ bind: () => ({
        run: async () => ({ meta: { changes: 1, last_row_id: 1 } }),
        first: async () => ({ cursor: 1 }),
      }) }) },
      CACHE: {
        put: async (key: string, value: string) => state.set(key, value),
        get: async (key: string) => state.get(key),
      },
    } as unknown as Env;
    const payload = {
      api, source: 'link', url: 'https://cfg.example.org/migu.json',
      importUrl: 'https://example.org/bundle.json', origin: 'example.org',
    };
    await appendSyncEvents(env, 7, [{
      eventId: 'link_1', deviceId: 'dev', localUserId: 'local', eventType: 'platform_api.upsert',
      entityId: 'migu', payload, createdAt: 1,
    }]);
    expect(await readEventArray(env, 'sync:platforms:7')).toEqual([expect.objectContaining(payload)]);
  });

  it('accepts an upsert carrying a platform object with an id', () => {
    expect(validSyncEventPayload('platform_api.upsert', { api })).toBe(true);
  });

  it('rejects an upsert without an api object', () => {
    expect(validSyncEventPayload('platform_api.upsert', {})).toBe(false);
    expect(validSyncEventPayload('platform_api.upsert', { api: 'migu' })).toBe(false);
    expect(validSyncEventPayload('platform_api.upsert', { api: [api] })).toBe(false);
  });

  it('rejects an api object without a usable platform id', () => {
    expect(validSyncEventPayload('platform_api.upsert', { api: { name: 'x' } })).toBe(false);
    expect(validSyncEventPayload('platform_api.upsert', { api: { platform: '' } })).toBe(false);
    expect(validSyncEventPayload('platform_api.upsert', { api: { platform: 42 } })).toBe(false);
    // 超长 id（> 128）也不该放过。
    expect(
      validSyncEventPayload('platform_api.upsert', { api: { platform: 'a'.repeat(129) } }),
    ).toBe(false);
  });

  it('accepts a removal with no payload', () => {
    expect(validSyncEventPayload('platform_api.remove', {})).toBe(true);
  });

  it('keeps the existing source rules untouched', () => {
    expect(validSyncEventPayload('custom_source.upsert', { source: { id: 's' } })).toBe(true);
    expect(validSyncEventPayload('custom_source.upsert', {})).toBe(false);
    expect(validSyncEventPayload('setting.set', { value: 'on' })).toBe(true);
  });

  it('allows large structured settings but still caps the value size', () => {
    // 榜单布局导入多家平台后会到 6~9 KB，旧的 4096 上限会把整批 push 打回 400，
    // 造成同步永久卡死。64 KiB 内必须放行。
    expect(validSyncEventPayload('setting.set', { value: 'x'.repeat(9000) })).toBe(true);
    expect(validSyncEventPayload('setting.set', { value: 'x'.repeat(64 * 1024) })).toBe(true);
    expect(validSyncEventPayload('setting.set', { value: 'x'.repeat(64 * 1024 + 1) })).toBe(false);
  });
});
