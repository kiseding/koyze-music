# koyze-api 同步服务

**Koyze** 的账号与跨设备同步服务。普通服务器与 Cloudflare Workers 共用同一套 API 和数据库迁移。不同部署的账号和数据各自独立，切换地址不会自动搬迁旧服务器的数据。

## 普通服务器 / NAS 部署

### Docker Compose

在仓库根目录执行以下命令。已有 `.env` 时直接编辑原文件。

```bash
cd workers
cp -n .env.example .env
```

在 `.env` 中设置 `ADMIN_USERNAME` 和 `ADMIN_PASSWORD`（12–128 个字符）。密码包含 `$` 或 `#` 时用单引号包裹。首次启动自动建库和创建管理员，之后修改 `.env` 不会重置已有账号的密码。默认关闭公开注册，可以通过 App 的「用户管理」创建账号。需要开放注册时设置 `ALLOW_REGISTRATION=true`。

```bash
docker compose up -d --build
docker compose ps
curl http://127.0.0.1:8787/api/health
```

健康检查应返回 `"status":"ok"`。按实际部署位置选择访问方式。

- **局域网**　将 `.env` 的 `BIND_IP` 设为服务器的局域网地址，例如 `192.168.1.10`，重新执行 `docker compose up -d`。检查地址也改用该 IP。App 选择 `http://`，填写 `192.168.1.10:8787`。HTTP 会明文传输账号和数据，仅在可信局域网使用。
- **公网**　保留默认 `BIND_IP=127.0.0.1`，在宿主机上用 HTTPS 反向代理转发到 `127.0.0.1:8787`。例如域名已指向服务器时，可在 Caddyfile 中使用下面的配置。App 使用默认 `https://`，填写 `sync.example.com`。地址末尾不用加 `/api`。如用 Nginx，建议将 `client_max_body_size` 设为 `16m` 或更高，以允许大音源快照上传。

```caddyfile
sync.example.com {
    reverse_proxy 127.0.0.1:8787
}
```

`PORT` 控制宿主机端口。容器使用 `sync-data` 命名卷保存 `/data`，更新代码后再次执行 `docker compose up -d --build` 即可升级。升级前停服并备份整个数据卷。`docker compose down -v` 会删除数据卷。

### 直接运行 Node.js

推荐 Node.js 24，使用内置 SQLite。进入 `workers/`，按上文配置 `.env`。直接运行时使用 `HOST` 指定监听地址，`PORT` 指定端口，`DATA_DIR` 指定数据目录，默认分别为 `127.0.0.1`、`8787` 和 `./data`。

```bash
npm ci
npm run build:server
node --env-file=.env dist/server.mjs
```

运行目录需保留 `migrations/` 和 `dist/` 的相对位置。进程管理器也可以直接注入环境变量后执行 `npm start`。每个数据目录运行一个实例。账号、歌单、同步事件及音源等存储在 `koyze.sqlite` 中，备份时停服并复制整个数据目录。可用 `npm run test:server` 在独立临时目录验证登录、同步和重启恢复。

## App 对接（`CloudApiClient`）

| 方法 | 路径 | 说明 |
|------|------|------|
| GET | `/api/health` | 健康检查 |
| GET | `/api/ping` | 轻量 ping |
| GET | `/api/version` | 构建版本 |
| POST | `/api/sync/push` | 批量上传同步事件 |
| GET | `/api/sync/pull` | 按游标增量拉取 |
| GET | `/api/sync/snapshot` | 读取账号完整快照 |
| GET | `/api/sync/account-status` | 查询账号数据状态 |
| POST | `/api/user/login` | 登录 → `{ token, username, role }` |
| POST | `/api/user/register` | 注册 |
| GET/POST | `/api/user/auth/verify` | 校验 Bearer token |
| POST | `/api/user/password` | 修改密码 |
| GET | `/api/user/list` | 收藏列表 + 云端歌单 |
| POST | `/api/user/list` | 保存收藏列表 / 歌单 |
| DELETE | `/api/user/playlist?id=` | 删除歌单 |
| POST | `/api/user/playlist/refresh` | 刷新导入歌单 |
| POST | `/api/user/love/add` | 添加收藏 |
| POST | `/api/user/love/remove` | 移除收藏 |
| POST | `/api/music/playlist/import` | 导入预览 / 保存（QQ / 酷我 / 网易，需登录） |
| * | `/api/admin/users` | 管理员用户 CRUD |

同步和歌单接口使用 `Authorization: Bearer <token>`。歌单导入同样需要登录，并对每个账号做了频率限制。

App 路径为 **设置 → 同步 → 同步服务器**。Cloudflare 用户可填写 `koyze-api.<account>.workers.dev` 并保留默认 HTTPS。

## Cloudflare Workers 自动部署

推送 `main` 且改动 `workers/`，或手动运行 **Deploy Workers API**：

`.github/workflows/deploy-workers.yml`

| Secret | 说明 |
|--------|------|
| `CLOUDFLARE_API_TOKEN` | Workers 编辑权限 |
| `CLOUDFLARE_ACCOUNT_ID` | Account ID |
| `D1_DATABASE_ID` | D1 库 ID |
| `KV_NAMESPACE_ID` | KV 命名空间 ID |
| `ADMIN_USERNAME` | 管理员用户名 |
| `ADMIN_PASSWORD` | 管理员密码 |

## 本机首次准备

```bash
cd workers
npm install
npx wrangler d1 create koyze-api
npx wrangler kv namespace create CACHE
# 把 id 写入 GitHub Secrets 或 wrangler.toml
npx wrangler d1 migrations apply koyze-api --local
npx wrangler secret put ADMIN_USERNAME
npx wrangler secret put ADMIN_PASSWORD
npm run deploy
```

本地调试：`npm run dev`  
类型检查：`npm run typecheck`

## D1 迁移

Schema 变更只通过 `workers/migrations/` + Wrangler 在部署时执行，请求路径不再跑 DDL。

- **本地**：`npx wrangler d1 migrations apply koyze-api --local`
- **生产**（在 Worker 部署前）：`npx wrangler d1 migrations apply koyze-api --remote`  
  CI（`deploy-workers.yml`）会在 dry-run/deploy 前自动 apply，并在遗留库缺少 `users.token_version` 时失败。

若远程库是旧版且没有 `token_version`，需先执行一次手动补丁，再跑常规 migrations：

```bash
npx wrangler d1 execute koyze-api --remote \
  --command "ALTER TABLE users ADD COLUMN token_version INTEGER NOT NULL DEFAULT 0"
```

未完成迁移时，除 `/api/ping` 与 `/api/version` 外的 `/api/*` 会返回 **503**（`服务尚未完成数据库迁移`）。

## 绑定

- **D1** `DB`：用户、歌单、设置  
- **KV** `CACHE`：缓存  
- **Durable Object** `RateLimiterDO`：登录限流（SQLite class，免费套餐）  
- `workers_dev = true`：启用 `*.workers.dev` 路由  

## 可观测性与错误关联

- Cloudflare Observability：**日志采样 10%**（`head_sampling_rate = 0.1`，含 invocation logs）、**链路采样 1%**（`head_sampling_rate = 0.01`）。
- 未处理异常对客户端只返回 `{ error: '服务器错误', requestId }`，并带 `X-Request-ID`；服务端结构化 `console.error` 含同一 `requestId` 与异常详情，便于关联。
- **禁止**在日志中写入密码、token、`Authorization`、请求 body 或其它凭证。
