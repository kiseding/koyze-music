# Koyze

<p align="center">
  <img src="assets/icon/app_icon.png" alt="Koyze" width="112" height="112">
</p>

> [!NOTE]
> **本项目衍生自 [yingjunda/LX-Music-Flutter-Mobile](https://github.com/yingjunda/LX-Music-Flutter-Mobile)。**
> Koyze 的初始代码库、目录结构与部分模块（自定义音源引擎、早期的内置平台元数据源、播放器与歌单
> 基础设施）来自该项目。上游仓库未声明开源许可证，因此其原始代码的版权归原作者所有；
> 本项目仅对自身新增与修改的部分适用 Apache License 2.0，详见 [NOTICE](NOTICE)。
> 如果你是上游作者并希望调整这里的署名方式，请提 Issue，我们会配合。

<p align="center">
  面向 Android、Android TV、Windows、iOS、macOS、Linux、HarmonyOS 与 Web 的跨平台音乐查找、播放和本地曲库管理工具。
</p>

> [!NOTE]
> 本项目已针对移动端（Android、iOS、HarmonyOS）、桌面端（Windows、macOS、Linux 专属三栏桌面主壳）与大屏电视端（Android TV 遥控器导航）分别做了交互与布局打磨；Web 端侧重轻量在线收听，部分依赖本地原生能力的特性按浏览器限制降级。

Koyze 使用 Flutter 构建，把在线音乐平台的**元数据**（搜索、歌单、榜单、歌词、封面）与本地文件、NAS 媒体库整合到同一套界面里。**核心代码不内置任何平台**：接入哪些平台完全由导入的平台配置（`platform.json`）驱动，设计缘由见 [ADR-0009](docs/adr/0009-platform-agnostic-core.md)。

**本项目不内置、也不分发任何音频音源。** 在线歌曲的播放地址全部由用户自行导入并启用的 LX Music 音源脚本解析；没有可用音源时，在线歌曲无法播放，也不会回落到任何内置通道。本地文件、NAS 与 Subsonic 不受影响。账号与跨设备同步可选用 Cloudflare Workers 或自建服务器。

> [!IMPORTANT]
> 本项目基于 Apache 2.0 许可证开源。仅用于技术研究和个人学习。请遵守所在地法律、平台服务条款与内容版权要求，不要将它用于侵犯版权或绕过付费授权。

## 界面预览

以下为 macOS 客户端实机截图，点击图片可查看原图。

| 发现音乐与待播队列 | 全屏播放器与逐字歌词 |
| :---: | :---: |
| [![发现音乐与待播队列](docs/screenshots/macos-home.png)](docs/screenshots/macos-home.png) | [![全屏播放器与逐字歌词](docs/screenshots/macos-player.png)](docs/screenshots/macos-player.png) |
| **排行榜** | **猜你喜欢** |
| [![排行榜](docs/screenshots/macos-charts.png)](docs/screenshots/macos-charts.png) | [![猜你喜欢](docs/screenshots/macos-recommend.png)](docs/screenshots/macos-recommend.png) |
| **歌手详情** | **设置** |
| [![歌手详情](docs/screenshots/macos-artist.png)](docs/screenshots/macos-artist.png) | [![设置](docs/screenshots/macos-settings.png)](docs/screenshots/macos-settings.png) |

## 下载

前往 [Releases](https://github.com/kiseding/koyze-music/releases) 获取当前版本 `v0.2.8` 的构建产物。安装后可在「设置 → 关于 → 检查更新」查看本版完整更新说明。

| 平台 | 文件 | 说明 |
| --- | --- | --- |
| Android | `Koyze-0.2.8-arm64-v8a.apk`<br>`Koyze-0.2.8-armeabi-v7a.apk`<br>`Koyze-0.2.8-x86_64.apk` | 按 ABI 拆分，已签名。旧版用户可在应用内检查更新。手动升级请下载对应架构的完整 APK，`.kzd` 差分包不能直接安装 |
| Android TV | `Koyze-0.2.8-tv-arm64-v8a.apk`<br>`Koyze-0.2.8-tv-armeabi-v7a.apk`<br>`Koyze-0.2.8-tv-x86_64.apk` | 电视/盒子专用构建（`KOYZE_TV=true`），复用桌面端布局并默认启用遥控器焦点导航与 Leanback TV 横幅 |
| Windows | `Koyze-Windows-x64.zip` | 免安装压缩包，解压后运行 `Koyze.exe` |
| macOS | `Koyze-macOS.zip` | 未签名 `Koyze.app`，首次打开需在“隐私与安全性”中放行 |
| Linux | `Koyze-Linux-x64.tar.gz` | 便携包，解压后运行 `koyze` |
| iOS | `Koyze-Apple-ID-Sideload.ipa` | 未签名，需自行用 Apple ID 侧载；不含小组件与 Live Activity 扩展 |
| HarmonyOS | `Koyze-0.2.8-ohos-arm64.hap`<br>`Koyze-0.2.8-ohos-x64.hap` | 已用发布证书签名，可直接 `hdc install`。真机用 arm64，x86_64 模拟器用 x64 |
| Web | 源码自带 `webapp/` | 见下方 [Web](#web) 构建章节，自行编译托管 |
| 校验 | `SHA256SUMS.txt`<br>`SHA256SUMS.<平台>.txt` | 全部产物的 SHA-256；另附按平台拆分的校验文件（android / android-tv / ios / macos / windows / linux / harmonyos） |

> [!TIP]
> 鸿蒙 HAP 的架构必须与设备匹配：`ohos-arm64` 用于 ARM64 真机，`ohos-x64` 用于 x86_64 模拟器。装错架构会在启动时崩溃。
>
> 校验产物完整性：把要校验的文件和 `SHA256SUMS.txt` 放在**同一个目录**，再执行 `sha256sum -c SHA256SUMS.txt`（macOS 用 `shasum -a 256 -c SHA256SUMS.txt`）。该文件只记录文件名、不记录构建机路径，因此必须同目录才能校验。

## 功能

### 界面与适配

- 全站采用纯原生 Cupertino 界面与 iOS 26 液态玻璃控件（开关常驻 `I / O` 状态图形、滑块、分段控件、60pt 液态玻璃子页顶栏）及 SF Symbols 27 矢量图标体系。
- **专属桌面端三栏主壳（Windows / macOS / Linux）**：
  - 左侧直通顶部导航栏（品牌标题 + 并排「云同步 / 深浅色切换」快捷卡 + 发现 / 库 / 自建歌单 + 底部固定下载管理 / 听歌统计 / 设置），支持展开态与图标折叠态平滑过渡；右侧提供可自由开关的实时歌词与待播队列抽屉。
  - 底部悬浮液态玻璃播控条：中央 5 键对称布局（含「词」一键开关桌面歌词窗）；宽屏下直接展示细轨道音量滑杆，窗口收窄隐藏横向音量条时，鼠标悬停在音量图标上会在播控条上方弹出同款液态玻璃纵向音量条，支持拖拽与滚轮调音。
  - 桌面端首页、排行榜（Bento 精选主榜 + 网格）、猜你喜欢（通栏私人漫游横幅 + 完整曲目表）、搜索页（带歌手头像热搜与中号专辑卡片）、歌手详情双栏页（左栏头像与专辑列表 + 右栏统一歌曲表）、下载管理工作台、云同步工作台、收藏列表与自建歌单全部按原生 1.0× 鼠标尺度重构，支持列头点击排序、右键菜单与已收藏红心常驻标识。
  - 桌面三端统一最小窗口尺寸（`900×600`），防止拖拽过窄破坏布局；Windows 端采用自绘沉浸式无边框标题栏、原生 DWM 硬件抗锯齿圆角、微软雅黑黑体与精细化关闭行为弹窗。
- **Android TV 大屏版**：复用桌面端布局，全面适配电视遥控器 D-Pad 方向键焦点漫游、确定/菜单键操作、返回键逐级回退与双击退出；提供独立 TV APK，普通 Android 设备亦可在设置中手动切换 TV 模式。
- 手机竖屏、平板与横屏车机共用一套响应式布局：横屏与车机深度适配 1920×720 等 8:3 座舱屏，独立左侧导航栏集成主 Tab 与底部胶囊入口，支持自动、1.0x、1.5x 与 2.0x 缩放（液态玻璃着色器按物理像素比精准折射不失真）。
- 鸿蒙设备连接 HiCar 认证车机或超级桌面后可自动进入车机模式，也可在设置中强制开启；其它平台可手动强制横屏。
- 移动端支持「经典平推」「锚点缩回」「卡片叠放」「灵动岛」四种页面转场预设（统一 45px 圆角、平滑圆角过渡与底页景深压暗）；切换明暗主题或强调色时从屏幕中心向外圆形扩散过渡。
- 首页快捷功能可逐项勾选并拖动排序（横屏默认展示均衡器卡片）；设置页内置实时搜索过滤；强调色可手动选择或跟随当前封面取色，深浅主题可跟随系统，玻璃质感的模糊与透明度可调。低内存设备默认关闭特效，也可手动切换。

### 搜索与音源

- 聚合搜索你导入的平台，以及本地曲库、NAS 乐库与收藏；搜索页提供来源下拉，可只搜某一来源，也支持搜索历史、热门搜索和分页加载。
- 搜索结果可按歌曲、歌手、专辑、歌单查看，并进入歌手与专辑详情继续浏览；常听歌手、搜索页热门歌手与歌手详情页头像均由导入的平台配置动态解析。
- 平台配置只提供元数据：搜索、歌单、榜单、歌词与封面，**不含任何音频地址解析**。
- 榜单页采用分级卡片：每个平台的首个榜单是全宽主卡，后两个并排；副卡封面铺满整卡、榜名压在左上角、左下角列出榜首两首，播放键比下方列表行更大。平台以图标胶囊分组，拿不到歌曲的榜单会整条隐藏，榜单设置中可按平台与单个榜单控制显示。
- 在线播放完全依赖你导入并启用的 LX Music 格式 JavaScript 音源；设置中可启用、编辑、导出并查看运行日志。
- 没有启用音源时，点击播放会明确提示，而不会静默回落到任何内置接口。
- 可从平台配置支持的歌单链接或数字 ID 导入公开歌单，无需登录对应平台。
- 在「设置 → 曲库与音源 → 平台接口」可查看每个平台实际发出的请求，编辑名称、地址与参数，或通过文件和链接替换平台 JSON。平台卡提供更新、换 API、导出、编辑、删除。点卡片上的「更新」只更新当前平台。
- 点右上角的刷新按钮可重新打开已保存链接的导入窗口。只有一个链接时直接拉取，有多个链接时先从下拉菜单按 JSON 文件名选择。共用同一链接的平台只列一项。发现新平台时默认只勾选新平台，也可以勾选标有「替换现有」的平台一起更新。确认后才会保存。
- 导入平台时可逐个勾选、拖动调整顺序，并显示平台图标；导入后的顺序会用于搜索来源与榜单。配置可声明 `iconUrl`、业务失败码、逐行歌词、静态榜单目录、`playlistVariants`（多套歌单链接规则）、`paging.hasMore`、`playlist.useForSearch`、`MM:SS`/`HH:MM:SS` 时长格式以及可选的 `vipCheckQuery`（VIP 检测样本曲），没有榜单接口的平台也能出现在榜单页。
- 平台配置文件（`platform.json`）是运行期交付文件，**不随应用内置**，请从你获取 Koyze 的同一渠道获取对应平台的配置。单个平台更新时优先使用配置声明的 `configUrl`（兼容 `updateUrl` / `jsonUrl`），右上角刷新优先使用原始导入链接，没有原链接时使用更新地址。链接只接受 HTTPS，配置通过声明式数据描述请求，支持签名与最多三步的多步调用。导入或更新平台配置后立即生效并自动清理过期检测结论与陈旧队列缓存，无需重启应用。
- 想自己写一份配置时，可参考 [平台配置范例](docs/platform-api-example.json)：两个完全虚构的平台演示了 GET/POST、签名、两步调用、静态与动态榜单、歌单分页与批量取详情、封面改写等写法，不指向任何真实服务。

### 播放与歌词

- 基于 `libmpv` 与 `audio_service`，支持后台播放、媒体通知和系统媒体控制。
- 支持顺序播放、随机播放、单曲循环、无限分页播放队列（全屏播放器支持顶部「歌词 / 队列」胶囊切换）、进度拖动与前后 10 秒跳转；快速连续切歌时会立即中止在途音频解析与缓冲加载，切歌响应干脆不卡死。
- 迷你播放器与全屏播放器共用封面样式，可在设置中预览并选择六种封面样式和六种切歌效果，横屏全屏播放器采用左右均衡布局与大/小封面精准收起转场。
- 自动预取后续歌曲并保存播放会话，可按设置在下次启动时恢复。
- 支持 LRC、逐字歌词、翻译歌词、腾讯 QRC 与网易 YRC，逐字歌词提供多种平滑填充/过渡效果与入场动效可选；手动滚动歌词采用仿 iOS 日期选择器的 3D 滚轮交互，带居中选中高亮条、时间戳跳转胶囊、逐行轻触震动反馈与松手物理磁吸对齐；歌词默认居中对齐（横竖屏统一，可在设置中切换靠左、居中或靠右），并可调整模糊、字号与时间偏移，导入 TTF/OTF 自定义字体。Android、iOS 和 HarmonyOS 开启锁屏歌词后，系统媒体卡片的歌手栏会收到当前歌词行，实际显示取决于系统卡片样式和锁屏隐私设置。
- 内置 10 段横向均衡器，提供预设与自定义频段调节；另有交叉馈送、响度均衡、播放淡入淡出、跳过开头静音、播放速度与人声优化的自适应实时频谱（Mel 感知分频 + 慢速 AGC + 稳态伴奏铺底抑制；关闭特效时自动降级为简洁静态声纹柱）。均衡器由 libmpv 的音频滤镜链实现，在所有使用该引擎的原生平台可用。
- 提供 128 kbps、320 kbps、FLAC、FLAC 24-bit 和 Hi-Res 目标音质；实际音质取决于音源返回的结果，界面显示最终值。
- 支持 10、15、30、60、90 分钟睡眠定时，也可选择「播完本曲」；可设置结束前 10 秒淡出。
- Windows、macOS 与 Linux 均提供独立悬浮桌面歌词窗，可置顶、拖动记忆位置、锁定穿透与滚轮/右键调整字号。

> [!NOTE]
> 音质选项代表向音源请求的目标音质。音源若没有对应资源，可在较低音质间降级；实际音质以播放器显示为准。

### 本地曲库与下载

- 递归扫描本地目录，并增量更新曲库。
- 支持 MP3、FLAC、M4A、AAC、WAV、OGG、Opus、WMA、APE、AIFF 和 ALAC。
- 读取歌曲标签与封面；缺少标签时可从文件名推断基本信息。
- Android 支持 MediaStore、系统目录授权（SAF）和从其他应用打开音频文件。
- iOS 支持通过系统文件选择器授权目录访问。
- 可在线匹配本地歌曲的元数据、封面与歌词，并提供实验性的标签写入功能。
- 导入同一份音频会自动跳过；旧版本已重复收录的相同文件在曲库中合并为一首，原文件全部保留。
- 扫描规则可跳过重复歌曲；首页「重复歌曲」页会按元数据比对，列出疑似重复并支持勾选移除。
- 下载任务支持并发、暂停、继续、重试、取消、进度与速度显示，以及仅 Wi-Fi 下载策略。
- 可更改下载目录，并在本地文件管理中把歌曲批量移动到系统公共目录。
- 下载完成的歌曲会自动加入本地曲库；播放缓存也可复用于下载。

### NAS 与自建媒体库

- 支持 Subsonic 兼容服务（Navidrome、Airsonic、Gonic）、Emby、Jellyfin、Plex、群晖 Audio Station 与 WebDAV（NAS、OpenList 或网盘目录）。
- 连接后可浏览服务器上的歌单与音乐库，并可把该服务器作为搜索源参与统一检索与播放队列。
- 账号密码或访问令牌只保存在本机钥匙串，不会上传到 Koyze 的同步后端。

### 歌单、统计与推荐

- 内置“我的收藏”和“本地音乐”，并支持创建自定义歌单。连接自建乐库后，歌单页和搜索下拉菜单会显示 NAS 入口。
- “智能歌单”默认收起，点击可原地展开最近播放、最近添加、最常播放和从未播放，曲目自动更新。
- 支持歌单内搜索、排序、拖动重排、批量收藏；歌单歌曲可左滑移除；收藏列表可检测重复歌曲并勾选要移除的版本。
- 备份导出为 `.koyze` 文件，内容为 JSON，恢复时也支持旧版 `.json`。除设置外还覆盖评分、导入的平台配置、自定义音源、AI 定时任务、推荐调校、播放历史、均衡器设置与本地扫描规则。恢复过程带事务回滚，避免只写入部分数据。
- 提供周、月、年和全部时间范围的播放统计，包括播放次数、时长、活跃天数、歌曲/歌手/专辑排行与每日趋势。
- 根据收藏和播放记录在本地建立偏好画像，再从在线音源生成推荐结果。
- 推荐结果可以被 AI 助手调整：置顶某几首、屏蔽某首歌或某位歌手、写一句口味提示。

> [!NOTE]
> 推荐功能需要至少 100 首收藏歌曲，推荐结果会缓存 12 小时。AI 改过的推荐会立刻重算。

### AI 助手

- 接入任意兼容 OpenAI `chat/completions` 的接口，填地址、模型名与密钥即可，密钥只进系统安全存储。
- 一句话说清要做什么，模型连续调用工具把事做完再回报结果；40+ 个操作覆盖播放控制、
  收藏与歌单、下载、音源、设置、「猜你喜欢」、均衡器、听歌统计、歌词、榜单和自己排的定时
  任务，全部走后台接口，不模拟点击。
- 修改类操作（播放、歌单、下载、设置等）可整体关闭；删歌单、清缓存、改本地文件标签、增删定时任务等不可撤销操作默认关闭，需在 AI 设置中单独授权。
- 支持定时任务：每天 / 每个工作日 / 每周几的某个时刻自动跑一句话，结果留在对话里；
  到点只在应用运行时执行，错过超过 6 小时的不补跑。
- 可以把「猜你喜欢」交给它：置顶歌曲、屏蔽歌曲或歌手、附加口味提示，随时一键还原。
- 也能调均衡器（开关 / 预设 / 逐频段增益）、读听歌统计与歌词、列榜单并直接播放，
  管理它自己的定时任务、在拷了新歌之后重扫本地曲库，还能把标题 / 歌手 / 专辑写进
  本地文件本身的 tag（不是只改应用里的显示）。平台没有均衡器实现、或容器写不进
  标签时它会直说，不会假装改成功。

> [!NOTE]
> 助手需要自行配置接口，应用不内置任何模型服务；模型需兼容 OpenAI `chat/completions` 与工具调用。

### 可选云同步

- 支持普通服务器（Node.js + SQLite，可用 Docker Compose 部署）和 Cloudflare Workers（D1 + KV + Durable Objects）。
- 支持账号注册、登录、修改密码和会话失效管理。
- 可同步收藏、自定义歌单、评分、导入的平台配置、自定义音源定义，以及更大范围的用户内容与设置（AI 定时任务、推荐调优、播放历史、均衡器设置、本地扫描规则等）。
- 搜索、播放、歌词和媒体文件不经过该后端；未配置服务器时，核心功能仍可正常使用。
- 自定义音源的启用状态仅保存在当前设备，不参与同步。

## 平台支持

| 平台 | 最低要求 | 平台能力与注意事项 |
| --- | --- | --- |
| Android | Android 7.0（API 24） | 后台播放、媒体通知、锁屏歌词、MediaStore、SAF 目录授权、音频文件打开、下载、均衡器、悬浮播放器与横屏/车机宽屏布局 |
| Android TV | Android 7.0（API 24）TV / 盒子 | 专属桌面端布局、遥控器 D-Pad 焦点导航、确认/菜单/返回键适配、Leanback 横幅与独立 TV 安装包 |
| Windows | Windows 10/11 x64 | 专属三栏桌面主壳、自绘沉浸式标题栏、最小窗口约束（`900×600`）、本地曲库、系统托盘、桌面歌词窗、关闭窗口时退出/隐藏选择、可选便携数据模式 |
| iOS | iOS 15.0 | 后台音频、锁屏歌词与文件目录授权；小组件、Live Activity 和灵动岛需要 iOS 16.1 及正确签名 |
| macOS | macOS 12.0 | 专属三栏桌面主壳、原生悬浮桌面歌词窗、最小窗口约束（`900×600`）与本地曲库；发布包未签名，需手动放行 |
| Linux | 带 GTK 3 的 x86_64 发行版 | 专属三栏桌面主壳、最小窗口约束（`900×600`）、便携 tar.gz、桌面歌词窗；运行依赖 GTK 3、libsecret、libjsoncpp 等系统库 |
| HarmonyOS | HarmonyOS 7.0（API 26） | arm64 真机与 x86_64 模拟器双架构 HAP；后台播放、AVSession 媒体控制，连接 HiCar 认证车机或超级桌面后自动进入车机模式，详见 [鸿蒙构建说明](docs/harmonyos.md) |
| Web | 现代浏览器（Chrome / Edge / Safari / Firefox） | 由 `webapp/` 的 Node 服务托管，同一个端口提供界面与 API。**主仓库 `lib/` 不为 Web 改动任何一行**，差异全部在 `scripts/web-patch/`，详见 [Web 部署说明](webapp/README.md)。浏览器里没有本地曲库扫描、下载落盘、锁屏媒体会话、桌面歌词窗、均衡器与悬浮窗 |

Web 版不是独立分支：`scripts/build-web.sh` 把源码复制到 `build/web-workspace/`
临时副本，在副本里施加 Web 补丁后再编译，因此上面六个原生平台的源码、CI
与产物完全不受影响。不想要 Web 支持时删掉 `scripts/web-patch/` 和 `webapp/`
即可。

## 快速开始

### 环境要求

- Flutter `3.44.0` 或更高版本；持续集成使用 Flutter `3.44.9`。
- Dart `3.12.0` 或更高版本（随 Flutter 提供）。
- Android：Android Studio/SDK 与 JDK 17。
- Windows：Visual Studio 2022，并安装“使用 C++ 的桌面开发”。
- iOS/macOS：macOS、Xcode 与 CocoaPods。
- Linux：`clang`、`cmake`、`ninja-build`、`pkg-config`、`libgtk-3-dev`、`liblzma-dev`、`libstdc++-12-dev`、`libsecret-1-dev`、`libjsoncpp-dev`。
- HarmonyOS：DevEco Studio 26.0.0（API 26）与鸿蒙 Flutter fork，版本必须整套自洽，详见 [docs/harmonyos.md](docs/harmonyos.md)。
- Web：Node.js 20 或更高版本（托管产物与音源运行时），构建时另需 Python 3 与 Pillow（生成 PWA 图标）。

### 运行应用

```bash
git clone https://github.com/kiseding/koyze-music.git
cd koyze-music
flutter pub get
flutter run
```

如果连接了多个设备，可先查看设备 ID：

```bash
flutter devices
flutter run -d <device-id>
```

首次启动会先显示云端账号登录页，可直接点「跳过这一步」；跳过后不影响本地播放与在线搜索，之后可随时在“设置 → 同步”里补上账号。进入设置后可调整默认搜索平台、播放/下载音质、缓存、下载策略、本地目录、NAS 服务器和自定义音源；设置项多起来以后，用设置页右上角的放大镜直接搜索——输入“音质”“wifi”“night”都能落到那一行。

应用不内置任何在线平台。首次使用在线搜索前，先在“设置 → 曲库与音源 → 平台接口”导入平台配置 JSON（获取渠道与 Koyze 的发布渠道一致）。导入新平台后，可点“前往设置”进入“LX音源”页面，按[自定义音源](#自定义音源)一节选择导入方式。

## 构建发行版

### Android

调试 APK：

```bash
flutter build apk --debug
```

Release 构建必须配置签名。在 `android/key.properties` 中填写：

```properties
storeFile=release.jks
storePassword=your-store-password
keyAlias=your-key-alias
keyPassword=your-key-password
```

将密钥文件放在与 `storeFile` 对应的位置，然后执行：

```bash
flutter build apk --release --split-per-abi
```

构建 Android TV 专用安装包（启用桌面布局与遥控器模式）：

```bash
flutter build apk --release --split-per-abi --dart-define=KOYZE_TV=true
```

### 应用内热更新

Android、iOS、Windows、macOS 和 Linux **首次都要安装一次启用 Shorebird 的完整版本**。已发布的 `v0.1.4` 和普通 Flutter 构建仍使用原有的 GitHub 整包更新。之后，Koyze 在启动时和「设置 → 关于 → 检查更新」中检查当前版本的补丁。有新正式版时优先提示正式版。

点击「下载补丁」后，应用会在后台下载并校验签名。关闭弹窗可以继续听歌，下载完成不会打断播放。补丁在下次完整启动时生效，切到后台再回来不会生效。重启后可在「检查更新」旁查看当前补丁编号。

| 平台 | 如何应用补丁 |
| --- | --- |
| Android、Windows、macOS、Linux | 选「稍后」或「立即重启」。立即重启会停止播放，需先等歌曲下载和云同步完成。Windows 缩到托盘仍在运行，手动重启时请彻底退出。 |
| iOS（含个人 Apple ID 侧载） | 在 App 切换器里上滑关闭 Koyze，再重新打开。自签时保留原版本号、构建号和 `shorebird.yaml`。补丁不会延长签名有效期，免费 Apple ID 的[描述文件仍需每 7 天续签](https://developer.apple.com/support/compare-memberships/)。 |

Flutter 界面和 Dart 功能可通过补丁更新，无需系统安装器。原生播放器、插件原生代码、系统权限、Flutter 引擎和当前基线不支持的资源变动仍需新版完整安装包。Android 的 `.kzd` 用于还原完整 APK，安装步骤与整包升级相同。HarmonyOS 继续使用 HAP，Web 部署后刷新页面即可。

**维护者配置**

1. 打开 [Shorebird 控制台](https://console.shorebird.dev)，选择所属组织。如果显示 **0 apps**，请先[安装 CLI](https://docs.shorebird.dev/getting-started/)，运行 `shorebird login`，将项目的 `pubspec.yaml` 复制到空的临时目录，在该目录运行 [`shorebird init --display-name Koyze`](https://docs.shorebird.dev/code-push/initialize/)。生成的 `shorebird.yaml` 里的 `app_id` 就是五个平台共用的应用 ID。如果已有 Koyze，直接点进应用，复制网址中 `/apps/` 后的那一段，或运行 `shorebird apps list` 查看 Koyze 所在行的第一列。`/orgs/` 后面的数字是组织编号。
2. 在 GitHub 仓库 **Settings → Secrets and variables → Actions** 中，选 **Variables → New repository variable**，名称填 `SHOREBIRD_APP_ID`，值填应用 ID。再选 **Secrets → New repository secret**，名称填 `SHOREBIRD_TOKEN`，值填有发布权限的 [Shorebird API 密钥](https://console.shorebird.dev/account/api-keys)。工作流直接读取仓库级配置。Android 沿用已有发布签名。CI 临时生成 `shorebird.yaml`，关闭自动下载，启用托管签名与严格验证，构建结束后恢复项目文件。
3. 递增版本和构建号，推送匹配 `pubspec.yaml` 的 `vX.Y.Z` 标签。五个平台会校验基线并上传编译产物到 Shorebird，再按原格式分发到 GitHub Releases。未配置 App ID 时使用普通 Flutter 构建。已配置 App ID 但缺少密钥时构建会报错。
4. 基于已发布的代码制作补丁，保持版本和构建号一致。在 Actions 手动运行 [Publish Shorebird patch](.github/workflows/patch.yml)，选择分支和目标平台（`all` 或单个平台）。`base_version` 一律填 `pubspec.yaml` 的 `X.Y.Z+N`。Android 的 `armeabi-v7a`、`arm64-v8a`、`x86_64` 分别自动加上 `1000`、`2000`、`4000` 的构建号偏移。其余平台使用原始版本。
5. 默认发到 `staging`。Android 和桌面端可在相应宿主机上运行 `shorebird preview --platform <平台> --track staging --app-id <应用ID> --release-version <实际基线版本>`，Android 需计入对应架构的偏移。iOS 从该标签的 [iOS 构建任务](.github/workflows/build-ios.yml) 下载 `Koyze-iOS-staging-<提交号>`，自行签名其中的 `Koyze-staging.ipa`。这个测试包只保留在 Actions 中 30 天，正式发布的 IPA 仍使用 `stable`。
6. 在测试设备上检查补丁、下载、完全重启并核对补丁编号，然后在 Shorebird 控制台将对应基线和平台的补丁推广到 `stable`。工作流也可直接选择 `stable`。撤回时核对各平台及 Android 的三个基线，客户端检查到撤回后会提示重启。详见 [Shorebird 测试与发布说明](https://docs.shorebird.dev/code-push/guides/staging-patches/)。

补丁由 Shorebird 托管和分发，无需自建服务器或部署 Koyze 云同步。[免费 Hobby 计划](https://shorebird.dev/pricing/)每月包含 5,000 次成功安装，五个平台共享额度。[达到上限](https://docs.shorebird.dev/code-push/troubleshooting/#what-your-users-get-at-the-install-limit)后，设备保留当前补丁，等额度恢复再接收更新或撤回。GitHub 整包更新仍可使用。

macOS 热更新构建保留 Intel 与 Apple Silicon 两种架构。当前 Flutter 3.44.9 需要 `com.apple.security.cs.allow-unsigned-executable-memory` 和网络客户端权限，脚本会核对应用的实际权限。发布后请保留原始签名，重新签名可能导致该版本的补丁无法安装，见 [Shorebird #3223](https://github.com/shorebirdtech/shorebird/issues/3223)。

### Windows

```bash
flutter build windows --release
```

输出位于 `build/windows/x64/runner/Release/`。发布时需要保留该目录内的 DLL、数据文件和可执行文件，不能只复制 `Koyze.exe`。

#### 便携数据模式

在 `Koyze.exe` 同级目录创建一个名为 `portable.flag` 的空文件，应用会将配置、曲库索引、下载记录和缓存写入同级的 `portable_data/`，而不是用户配置目录。

> [!TIP]
> GitHub Actions 生成的 Windows ZIP 是免安装压缩包，但默认仍使用用户配置目录。需要数据也随目录移动时，请自行添加 `portable.flag`。

### macOS

```bash
flutter build macos --release
```

输出位于 `build/macos/Build/Products/Release/Koyze.app`。仓库产出的 ZIP 未做代码签名与公证，分发前需自行配置开发者证书。

### Linux

```bash
flutter build linux --release
```

输出位于 `build/linux/x64/release/bundle/`，需要连同 `lib/` 与 `data/` 一起分发：

```bash
tar -C build/linux/x64/release/bundle -czf Koyze-Linux-x64.tar.gz .
```

### iOS

```bash
cd ios
pod install
cd ..
flutter build ios --release
```

需要在 Xcode 中为主应用和 Widget Extension 配置开发团队、Bundle ID、App Group 以及签名。只验证编译而不签名时可以使用：

```bash
flutter build ios --release --no-codesign
```

### HarmonyOS

```bash
flutter build hap --release --no-codesign --target-platform ohos-arm64
flutter build hap --release --no-codesign --target-platform ohos-x64
```

`ohos-arm64` 用于 ARM64 真机，`ohos-x64` 用于 x86_64 模拟器，单次构建只产出一个架构。默认产物未签名，安装到真机前需要用 `scripts/ohos/sign-hap.sh` 配合发布证书与 profile 签名；CI 产出的 HAP 已完成签名，可直接 `hdc install`。

工具链版本锁定、引擎与 AOT 生成器一致性门禁、签名所需 Secrets 等细节见 [docs/harmonyos.md](docs/harmonyos.md)。

### Web

Web 产物由 `webapp/` 的 Node 服务托管，同一个端口提供界面与 API：

```bash
./scripts/build-web.sh                 # 产物写入 webapp/public/
cd webapp && node server/index.js      # 打开 http://127.0.0.1:8080
```

需要 Flutter 3.44.9（与 CI 一致），可用 `FLUTTER_BIN=/path/to/flutter` 指定路径。

也可以用 Docker 一把构建 + 运行，镜像里自带 Flutter SDK，不需要本机装环境：

```bash
cd webapp && docker compose up --build
# 国内网络下换镜像源，构建会快很多：
# KOYZE_FLUTTER_MIRROR=https://storage.flutter-io.cn \
# KOYZE_PUB_MIRROR=https://pub.flutter-io.cn docker compose up --build
```

Docker 构建的 context 是仓库根目录（要编译 `lib/`），分两阶段：先用 Flutter
SDK 编出 Web 产物，再把产物与 Node 服务打进 `node:22-alpine`。运行镜像约
几十 MB，暴露 8080 端口并带 `HEALTHCHECK`。细节见 [webapp/README.md](webapp/README.md)。

CI 里 `build-web-docker.yml` 会在**代码或配置变动 push** 时构建这个镜像并起容器冒烟测试
（健康检查、界面产物、口令拦截），所以镜像坏掉不会等到部署才发现；仅修改文档/说明类文件时不触发。

构建脚本会先把源码同步到 `build/web-workspace/` 副本，再依次做三件事：
把 `import 'dart:io'` 收敛改写为 Web 安全的 `io_shim`、覆盖 Web 专用实现、
用锚点替换改动少数必须动的主源码文件。**主仓库 `lib/` 一行不改**，锚点没命中
会直接构建失败而不是静默跑旧逻辑。

> [!NOTE]
> 浏览器里不能设置 `Referer` / `User-Agent` 这类禁止头，也不能直连第三方域名。
> 因此平台接口的请求统一改写到同源的 `/api/proxy`，封面字节走 `/api/stream`，
> 由服务端代发并注入防盗链头。

## 自定义音源

这是在线音频的**唯一来源**。Koyze 不附带、不内置、也不代下载任何音源脚本，仓库与发行包中都不包含音频地址解析代码。

在“设置 → 曲库与音源 → LX音源”中可选择以下导入方式。

- 选择本地 `.js` 文件（最大 2 MiB）。
- 粘贴 LX Music 格式脚本或 Koyze 导出的 JSON 配置。
- 填写 HTTPS 直链下载脚本。

脚本可声明支持的平台、操作和音质。Koyze 同一时间只启用一个自定义音源，启用新音源会停用原音源。

- 从 HTTPS 链接导入的脚本会记住原地址，卡片上的「更新」可按原链接重新取回并原地更新；更新或启用音源后会自动在后台预热新引擎、清除该源旧的失效检测结论并刷新在途播放状态，iOS / macOS 侧亦按 `JSContext` 隔离多运行时桥接，更新后无需重启应用即可稳定听歌。
- “LX音源”页可对脚本做平台、音质与 VIP 曲目取样检测（支持冷启动超时重试与反试听片段完整音频校验），显示细进度并可随时取消，结果保存为检测报告；若平台配置声明了 `vipCheckQuery` 且检测出可完整播放 VIP 样本曲，音源卡片与平台详情会显示金色 `VIP` 徽标。

> [!WARNING]
> 自定义音源是可执行 JavaScript。应用会进行格式检查、超时和部分危险模式检测，但这不是安全沙箱，脚本仍可发起网络请求。只导入来源可信、内容经过审查的脚本。

## 部署可选同步服务

不需要跨设备同步时，可以跳过本节。使用同步时，下面两种部署方式任选其一。首次登录或在「设置 → 同步」里选择协议、填写地址，默认 HTTPS，可直接粘贴完整网址，选择「无前缀」可自行输入完整地址。

### 普通服务器 / NAS

进入 `workers/`，复制 `.env.example` 为 `.env`，设置管理员账号和密码，再执行 `docker compose up -d --build`。默认只监听宿主机回环地址，局域网访问请将 `BIND_IP` 设为服务器的局域网 IP。也可以直接用 Node.js 运行。详见 [自建同步服务部署说明](workers/README.md)。

### Cloudflare Workers 资源准备

后端位于 `workers/`，要求 Node.js 20 或更高版本（部署工作流使用 Node.js 24）、Cloudflare 账号和 Wrangler 登录状态。

```bash
cd workers
npm ci
npx wrangler login
npx wrangler d1 create koyze-api
npx wrangler kv namespace create CACHE
```

将命令返回的 D1 `database_id` 和 KV `id` 填入 `workers/wrangler.toml` 对应占位项，然后执行数据库迁移：

```bash
npx wrangler d1 migrations apply koyze-api --remote
```

### 手动部署与 Worker 密钥

```bash
npm run deploy
npx wrangler secret put ADMIN_USERNAME
npx wrangler secret put ADMIN_PASSWORD
```

请在首次注册或登录前设置管理员账号与密码。部署完成后检查：

```bash
curl https://<your-worker>.workers.dev/api/health
```

然后在 Koyze 的“设置 → 同步”中填写该 HTTPS 地址。登录令牌会保存在系统安全存储中，并按服务器来源隔离。

### 使用 GitHub Actions 自动部署

仓库内的 `.github/workflows/deploy-workers.yml` 会在以下情况运行：

- `main` 分支中的 `workers/**` 或部署工作流本身发生变化。
- 在 GitHub 的“Actions → Deploy Workers API”页面手动选择“Run workflow”。

运行前，进入仓库的“Settings → Secrets and variables → Actions → Repository secrets”，添加以下 6 个 Secret：

| Repository Secret | 填写内容 | 用途 |
| --- | --- | --- |
| `CLOUDFLARE_API_TOKEN` | Cloudflare API Token | 远程执行 D1 迁移、部署 Worker 和写入 Worker Secret |
| `CLOUDFLARE_ACCOUNT_ID` | Worker 所属 Cloudflare 账号的 Account ID | 指定 Wrangler 操作的账号 |
| `D1_DATABASE_ID` | `npx wrangler d1 create koyze-api` 返回的数据库 UUID | 替换 `wrangler.toml` 中的 D1 占位符 |
| `KV_NAMESPACE_ID` | `npx wrangler kv namespace create CACHE` 返回的命名空间 ID | 替换 `wrangler.toml` 中的 KV 占位符 |
| `ADMIN_USERNAME` | 初始管理员用户名 | 部署后写入 Worker，并用于登录健康检查 |
| `ADMIN_PASSWORD` | 足够强的初始管理员密码 | 部署后写入 Worker，并用于登录健康检查 |

当前工作流不读取 GitHub Repository Variables，以上项目必须添加在 **Repository secrets**，不是 Variables。D1 和 KV 资源需要提前创建，填写的是资源 ID，不是 `koyze-api` 或 `CACHE` 这两个名称。

创建 `CLOUDFLARE_API_TOKEN` 时，可从 Cloudflare 的“Edit Cloudflare Workers”模板开始，并额外授予所选账号的 **D1 Edit** 权限；资源范围应尽量只包含实际部署账号。可参考 [Cloudflare GitHub Actions 指南](https://developers.cloudflare.com/workers/ci-cd/external-cicd/github-actions/) 与 [API Token 权限列表](https://developers.cloudflare.com/fundamentals/api/reference/permissions/)。

也可以使用 GitHub CLI 逐项设置，命令会安全地提示输入 Secret 内容：

```bash
gh secret set CLOUDFLARE_API_TOKEN
gh secret set CLOUDFLARE_ACCOUNT_ID
gh secret set D1_DATABASE_ID
gh secret set KV_NAMESPACE_ID
gh secret set ADMIN_USERNAME
gh secret set ADMIN_PASSWORD
```

配置完成后手动运行工作流。它会依次执行 Workers 类型检查与测试、把 D1/KV ID 注入临时的 `wrangler.toml`、应用远程迁移、部署 Worker、上传管理员凭据，并验证 `/api/health`、管理员登录和令牌校验。工作流中的占位符替换只发生在 Actions Runner 内，不会修改仓库文件。

> [!WARNING]
> 如果复用旧版 D1，且已有 `users` 表缺少 `token_version` 字段，工作流会主动停止，不会继续部署。请先备份数据库并完成对应的一次性结构迁移，再重新运行 Actions；全新数据库不受影响。

### 本地调试 Workers

在 `workers/.dev.vars` 中配置本地密钥（该文件已被 Git 忽略）：

```dotenv
ADMIN_USERNAME=admin
ADMIN_PASSWORD=replace-with-a-strong-password
```

初始化本地 D1 并启动开发服务器：

```bash
cd workers
npm ci
npx wrangler d1 migrations apply koyze-api --local
npm run dev
```

后端包含登录与注册限流、PBKDF2-SHA256 密码派生、7 天 HS256 会话令牌、令牌版本失效、增量事件同步与快照同步。生产环境请使用足够强的管理员密码，并妥善保管 Cloudflare 密钥。

## 项目结构

```text
Koyze/
├─ lib/
│  ├─ core/                 # 通用模型、服务、主题与基础组件
│  ├─ features/             # 搜索、播放、歌单、本地曲库、NAS、下载、同步等功能
│  ├─ l10n/                 # 本地化 ARB 与生成的文案访问层
│  └─ router/               # go_router 路由
├─ test/                    # Flutter 单元、组件与服务测试
├─ android/                 # Android 原生配置与桥接
├─ ios/                     # iOS 主应用、Widget 与 Live Activity
├─ macos/                   # macOS Runner 与配置
├─ linux/                   # Linux Runner 与 CMake 配置
├─ windows/                 # Windows Runner、系统托盘、桌面歌词窗与便携模式
├─ ohos/                    # HarmonyOS 工程（ArkTS 入口与签名配置）
├─ workers/                 # 自建服务器和 Cloudflare Workers 共用的同步后端、迁移与测试
├─ webapp/                  # Web 部署：Node 服务（静态产物 + 音源运行时 + 代理）
├─ assets/                  # 应用图标与随包资源
├─ shaders/                 # 液态玻璃、播放器频谱等着色器
├─ tool/                    # 本地开发与测试脚本
├─ docs/                    # 鸿蒙构建说明、API 参考、依赖基线、ADR 与截图
├─ scripts/ohos/            # HAP 签名脚本
├─ scripts/build-web.sh     # Web 构建入口（在临时副本里施加补丁）
├─ scripts/web-patch/       # 全部 Web 差异：补丁源码、锚点替换、图标生成
├─ third_party/             # 仓库内使用的第三方源码
└─ .github/                 # 工作流、发布校验与文档链接检查脚本
```

核心数据流：

```mermaid
flowchart LR
    UI[Flutter 页面与组件] --> State[Riverpod 状态与业务服务]
    State --> Sources[MusicSourceService]
    Sources --> Platforms[导入的平台配置]
    Sources --> Custom[自定义 JavaScript 音源]
    Sources --> Nas[NAS 媒体库]
    State --> Player[播放器与队列]
    Player --> Audio[audio_service / libmpv]
    Player --> Cache[播放缓存与下载]
    State --> Local[本地曲库、歌单与偏好]
    State --> Sync[可选同步客户端]
    Sync --> Worker[Cloudflare Worker]
    Worker --> D1[(D1)]
    Worker --> KV[(KV)]
    Worker --> DO[Durable Object 限流]
```

## 开发与测试

Flutter 静态检查和不依赖外部网络的测试：

```bash
flutter analyze --fatal-infos
flutter test --exclude-tags live
```

带 `live` 标签的测试会访问真实音乐平台接口，容易受网络、地区限制和第三方接口变化影响，请按需单独运行：

```bash
flutter test --tags live
```

Workers 的测试、TypeScript 类型检查和批处理结构检查：

```bash
cd workers
npm ci
npm run validate
```

持续集成按职责拆分：`quality.yml` 在 Pull Request、推送 `main` 与 `v*` 标签时跑分析、4 分片测试、Workers 校验与文档链接检查，是唯一的分析 / 全量测试门禁；各平台构建在推送 `main` 或 `v*` 标签时运行，只负责出包；`build-web-docker.yml` 在代码或配置变更 push 时构建 Web 镜像并做容器冒烟测试。仅修改 `**.md`、`docs/**`、`LICENSE*`、`NOTICE*` 等文档/说明类文件时，不会自动触发任何构建工作流（`v*` 发版标签仍正常触发全量发版）。标签构建会把产物上传到对应的 GitHub Release；全部平台构建结束后，`release-checksums.yml` 从 Release 下载产物并汇总出唯一的 `SHA256SUMS.txt`。

| 工作流 | 覆盖范围 | 产物 / 检查 |
| --- | --- | --- |
| `quality.yml` | 质量门禁 | Flutter `analyze --fatal-infos`、4 分片测试、Workers 校验、文档链接检查 |
| `build-android.yml` | Android | `Koyze-<版本>-<abi>.apk` |
| `build-android-tv.yml` | Android TV | `Koyze-<版本>-tv-<abi>.apk` |
| `build-windows.yml` | Windows | `Koyze-Windows-x64.zip` |
| `build-macos.yml` | macOS | `Koyze-macOS.zip` |
| `build-linux.yml` | Linux | `Koyze-Linux-x64.tar.gz` |
| `build-ios.yml` | iOS | `Koyze-Apple-ID-Sideload.ipa` |
| `patch.yml` | 手动发布热更新 | Android、iOS、Windows、macOS、Linux，可选 `staging` 或 `stable` |
| `build-harmonyos-online.yml` | HarmonyOS | `Koyze-<版本>-ohos-arm64.hap`、`Koyze-<版本>-ohos-x64.hap` |
| `build-web-docker.yml` | Web | Docker 镜像构建与容器冒烟测试 |
| `release-checksums.yml` | 发布校验 | 各平台 `SHA256SUMS.<平台>.txt` 汇总为 `SHA256SUMS.txt` |
| `deploy-workers.yml` | 同步后端 | Cloudflare Worker |

正式 Android 产物需要在仓库 Secrets 中提供签名材料；HarmonyOS 产物需要发布证书与 profile，缺少任意一项都会构建失败，不会上传无法安装的 unsigned HAP。

文档里的本地 Markdown 链接由 `.github/scripts/check_md_links.sh` 校验，本地可直接运行：

```bash
bash .github/scripts/check_md_links.sh
```

它只检查**真正的**链接，围栏代码块与行内代码里的括号不会被当成链接（这个区别来自一次真实的误报，已由 `test/docs/markdown_links_test.dart` 钉住）。

> [!NOTE]
> `build-macos.yml` 与 `build-ios.yml` 跑在 `macos-15-intel` 池。GitHub 免费额度下的 macOS runner 容量紧张，**排队满 15 分钟会被系统取消**，此时 job 的 `runner_name` 为空、一个 step 都没执行——看起来是红色但和代码无关。从 job 详情里确认这两个特征后直接点重新运行即可。不要试图用 `runs-on: [macos-15-intel, macos-15]` 让 GitHub 二选一：数组是 AND 语义，那样写会让 job 永远排不上。

## 数据与隐私说明

- 本地歌单、搜索历史、播放记录、下载记录、曲库索引、导入的平台配置、自定义音源定义、NAS 凭据与多数设置默认保存在设备上。
- 云同步是可选能力，不会代理搜索请求、播放地址、歌词或媒体文件。
- 启用了热更新的 Android、iOS、Windows、macOS 和 Linux 版本会访问 `api.shorebird.dev` 和 `cdn.shorebird.cloud`。补丁检查和安装报告包含匿名安装标识、应用与补丁版本、平台和处理器架构，不包含歌单或播放记录。
- JSON 备份可能包含歌单、平台配置、自定义音源、播放历史与设置，分享前请检查其中是否有不希望公开的信息。
- 清除缓存不会等同于删除下载；退出云账号也不会自动删除本地曲库和歌单。

## 常见问题

**必须部署 Workers 才能使用吗？** 不需要。账号与跨设备同步可选用自建服务器或 Workers。搜索、歌词、本地曲库、NAS 乐库、歌单都能在本机使用。在线播放与下载需要你自备音源。

**为什么选择无损后最终播放的是较低音质？** 你使用的音源可能不提供该音质，链接也可能暂时失效。Koyze 会在较低音质间降级，并在播放器中显示实际音质。

**为什么推荐页面没有结果？** 需要至少 100 首收藏歌曲才能建立偏好画像。收藏达到要求后重新生成即可。

**为什么搜到了歌却播不了？** 平台配置只负责找到这首歌，不提供音频地址。点播放时如果没有启用音源，或音源不支持该平台 / 该曲目，就会解析失败。请先在“设置 → 曲库与音源 → LX音源”导入并启用音源。

**以前不装音源也能播，为什么现在不行？** 旧版本把四家平台的取址逻辑写死在应用里，这正是版权风险所在。现在核心代码不再内置任何平台（见 [ADR-0009](docs/adr/0009-platform-agnostic-core.md)），平台接入完全由导入的配置驱动，只保留元数据与通用执行器。

**Windows 压缩包为什么没有把数据放在应用目录？** 免安装与便携数据模式是两回事。请在 `Koyze.exe` 同级创建 `portable.flag` 后再启动应用。

**鸿蒙应该装哪个 HAP？** 真机（ARM64）用 `ohos-arm64`，x86_64 模拟器用 `ohos-x64`。装错架构会在启动时因引擎与快照不匹配而崩溃，卸载后重装正确架构即可。

**Web 版和原生版是两套代码吗？** 不是。`lib/` 只有一份，Web 差异全在 `scripts/web-patch/`，构建时在临时副本里施加。因此各平台共享同一套功能与界面，浏览器没有对应能力的地方会显式降级，而不是维护两套并行的 UI。

**Web 版为什么没有均衡器和本地曲库？** 这些能力依赖平台实现（音频特效通道、文件系统扫描），浏览器里没有对应接口；下载也不会落到本地目录，锁屏媒体会话、桌面歌词窗与悬浮窗同样不适用。界面会明确提示不支持，而不是静默失败。

## 许可证

本项目**新增与修改的部分**使用 [Apache License 2.0](LICENSE) 授权。

本项目衍生自 [yingjunda/LX-Music-Flutter-Mobile](https://github.com/yingjunda/LX-Music-Flutter-Mobile)，该上游仓库未声明开源许可证，其原始代码的版权归原作者所有，**不在 Apache-2.0 授权范围内**。完整的归属说明与受影响文件清单见 [NOTICE](NOTICE)。如果你需要使用上游衍生部分的代码，请自行联系上游作者取得授权。

`third_party/` 中的组件按其各自许可证执行。
