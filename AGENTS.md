# Koyze Agent 协作规范

本文件为所有接入本仓库的 AI 编程助手提供项目约束与发版决策标准。

## 1. 发版与 Shorebird 热更新决策规则

当用户说「发版」「发更新」「推送新版」时，**先执行** `git diff --name-only <上一个v*标签>..HEAD`，按改动范围自动判断走热补丁还是整包发版，并在动手前向用户确认：

| 改动范围 | 推荐方式 | 操作要点 |
| --- | --- | --- |
| **仅改动 `lib/**`（Dart 逻辑/UI）或 `test/**`**，且无需同步鸿蒙 | **Shorebird 热更新补丁**（几分钟全端生效） | **不要修改版本号，不要打新 `v*` 标签**。推送代码到 `main` 后，手动触发 `.github/workflows/patch.yml`（`base_version` 填当前 `pubspec.yaml` 的 `X.Y.Z+N`，频道可选 `staging` 或 `stable`）。 |
| 改动了 `pubspec.yaml` / `pubspec.lock`、任意原生目录（`android/` `ios/` `macos/` `windows/` `linux/` `ohos/`）、`assets/`、`shaders/`、权限配置，或需要同步 **HarmonyOS** / 发布新功能版本 | **整包发版** | 同步更新下方 4 处版本号，提交并打 `vX.Y.Z` 标签推送，同时创建/更新 GitHub Release。 |

> 说明：Shorebird 覆盖 Android、iOS、Windows、macOS、Linux 五端；HarmonyOS 不使用 Shorebird，若本次修复需要鸿蒙用户同步收到，走整包发版。

## 2. 整包发版检查清单

1. **同步更新 4 处版本号**：
   - `pubspec.yaml`：`version: X.Y.Z+N`
   - `pubspec_ohos.yaml`：`version: X.Y.Z+N`
   - `lib/core/app_version.dart`：`kAppVersion = 'X.Y.Z'`
   - `ohos/AppScope/app.json5`：`versionName` 与 `versionCode`
2. **同版本号重发（重打已有 `vX.Y.Z` 标签）**：必须递增构建号 `+N`（例如 `0.2.2+25` → `0.2.2+26`），否则 Shorebird 会拒绝上传重复的基线版本。
3. **检查 Web 补丁同步**：`scripts/web-patch/` 覆写了部分核心文件（如 `custom_source_engine.dart` 等）。修改 `lib/` 中这些类的公开方法签名时，**必须同步更新 `scripts/web-patch/` 对应文件**，否则 `Build Web image` 会编译失败。
4. **验证门禁**：
   - CI 锁定 Flutter `3.44.9` 且执行 `flutter analyze --fatal-infos`，不得引入任何新的 warning/info（本机若为更高版本 Flutter，忽略仅属高版本 SDK 的 `cupertino.dart` 弃用提示即可）。
   - 修改 Markdown 文档后运行 `bash .github/scripts/check_md_links.sh` 确认无坏链。
   - 仅改动 `**.md` / `docs/**` 不会触发任何构建工作流。

## 3. 核心架构铁律

- **客户端零内置平台 / 零内置音源**：严禁在客户端代码（`lib/`）里硬编码具体音乐平台 ID、域名或音频取址逻辑（见 [ADR-0009](docs/adr/0009-platform-agnostic-core.md)）。平台接口配置统一维护在外部平台 JSON（如 `kiseding/koyze-source`），客户端只做通用解析执行器。
- **不把凭据写入仓库或 `.git/config`**：推送如需令牌，仅在单次命令 URL 中临时使用，禁止持久化到仓库配置。
