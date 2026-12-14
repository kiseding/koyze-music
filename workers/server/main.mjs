import { createServer } from 'node:http';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import worker from '../src/index';
import { checkSchemaReady } from '../src/db/schema';
import { seedAdminUser } from '../src/routes/user/auth';
import { openStorage } from './storage.mjs';

const host = process.env.HOST || '127.0.0.1';
const port = Number(process.env.PORT ?? 8787);
const username = process.env.ADMIN_USERNAME?.trim();
const password = process.env.ADMIN_PASSWORD;
if (!username || !/^[\w\-一-鿿]{1,32}$/u.test(username) || !password || password.length < 12 || password.length > 128) {
  throw new Error('Set ADMIN_USERNAME (1–32 letters, digits, Chinese characters, _ or -) and ADMIN_PASSWORD (12–128 characters)');
}
const storage = openStorage(process.env.DATA_DIR || './data');
const env = {
  ...storage.bindings,
  ADMIN_USERNAME: username,
  ADMIN_PASSWORD: password,
  ALLOW_REGISTRATION: process.env.ALLOW_REGISTRATION === 'true',
};
if (!(await checkSchemaReady(env)).ready || !(await seedAdminUser(env)).ready) {
  throw new Error('Sync database or administrator initialization failed');
}

const ctx = {
  waitUntil(task) {
    Promise.resolve(task).catch(error => console.error('Background task failed', error));
  },
};

const server = createServer(async (req, res) => {
  try {
    const headers = new Headers();
    for (const name of ['content-type', 'content-length', 'authorization', 'origin', 'user-agent']) {
      if (req.headers[name]) headers.set(name, req.headers[name]);
    }
    headers.set('CF-Connecting-IP', req.socket.remoteAddress ?? 'unknown');
    const init = { method: req.method, headers };
    if (req.method !== 'GET' && req.method !== 'HEAD') {
      init.body = Readable.toWeb(req);
      init.duplex = 'half';
    }
    const request = new Request(`http://localhost${req.url}`, init);
    const response = await worker.fetch(request, env, ctx);
    res.writeHead(response.status, Object.fromEntries(response.headers));
    if (response.body) await pipeline(Readable.fromWeb(response.body), res);
    else res.end();
  } catch (error) {
    if (res.destroyed) return;
    if (res.headersSent) return res.destroy();
    console.error('Request failed', error.message);
    res.writeHead(500, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ error: '服务器错误' }));
  }
});
server.listen(port, host, () => {
  console.log(`Koyze sync listening on ${host}:${server.address().port}`);
});
server.on('close', () => storage.close());
for (const signal of ['SIGTERM', 'SIGINT']) process.once(signal, () => server.close());
