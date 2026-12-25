# PROGRESS.md — 阅微（Yuewei）研发里程碑全景大盘

本文档如实记录各研发阶段的核心交付、Git 提交锚点与实测门禁指标，所有数据均来自仓库实测与真机回归结果。

---

## 里程碑总览

| 阶段 | Git Commit | 状态 | 核心主题 | 关键实测门禁 |
| :--- | :--- | :--- | :--- | :--- |
| **M1** | `b8465dd` | 已完成 | 基础工程、八套主题、书源详情自愈、五模式翻页 | 工程冷启、5 源全链路、5 模式翻页打通 |
| **M2** | `dc8469f` | 已完成 | 本地 TXT/EPUB、18680 Wi-Fi 传书、书签与全文搜书 | `48/48` 测试全绿 · 三轮真机 E2E 闭环 |
| **M3** | `f1e753e` | 已完成 | 双端 TTS 听书、WebDAV 云同步、12 组书源扩充 | `64/64` 测试 · `0` analyze issues · 最大 `348` 行 · K60 三轮零缺陷 |
| **M4** | `6f8c79e` | 已完成 | 仓库门面、治理文档体系、GitHub Actions CI/CD 与 iOS 对等核验 | CI Run `#45515717930` 全绿（门禁单测 + Android APK + `macos-latest` iOS 无签名构建）· `v1.0.0` 发版就绪 |
| **M5** | `v1.0.1` | 已完成 | 24 项全量加固、v4 索引升级与 GitHub Release 应用内在线更新 | `78/78` 测试 · `0` analyze issues · `131` 文件最大 `348` 行 · K60 两轮零缺陷 |
| **M6** | `v1.1.0` | 已完成 | 全局后台听书胶囊、双端系统媒控、轻量自定义字体与自适应双页排版 | `101/101` 测试 · `0` analyze issues · `145` 文件最大 `349` 行 · K60 两轮零缺陷 |
| **M7** | `v1.2.0` | 已完成 | 划线批注与 Markdown 导出、书架分组/多选、心流统计、冷启动节流追更 | `135/135` 测试 · `0` analyze issues · `180` 文件最大 `348` 行 · K60 两轮零缺陷 |
| **M8** | `v1.3.0` | 已完成 | 精美书摘图、跨书笔记 `/notes`、简繁与正文净化、EPUB 插图、TXT 自选分章与自定义封面、WebDAV 自动同步 | `176/176` 测试 · `0` analyze issues · `214` 文件最大 `348` 行 · K60 两轮零缺陷 |
| **v1.3.1** | `1.3.1+6` | 已完成 | 在线更新多节点分片加速与 Wi-Fi 后台静默更新 | `186/186` 测试 · `0` analyze issues · `222` 文件最大 `348` 行 · K60 真机 E2E 零缺陷 |
| **v1.3.2** | `1.3.2+7` | 已完成 | 笔趣阁ZWX 全量分页/重抓修复与标准月历心流热力图重构 | `189/189` 测试 · `0` analyze issues · `224` 文件最大 `348` 行 · K60 双主题零缺陷 |
| **v1.3.3** | `1.3.3+8` | 已完成 | 修复更新缓存错装旧版漏洞、强制 SHA-256 校检与版本化产物命名 | `190/190` 测试 · `0` analyze issues · `224` 文件最大 `348` 行 · 解除 macOS 阻塞发版 |
| **v1.3.4** | `1.3.4+9` | 已完成 | 重构目录固定行高居中定位与中阿数字高亮搜索、对齐书内搜索偏移、修复顶栏返回拦截 | `199/199` 测试 · `0` analyze issues · `229` 文件最大 `348` 行 · K60 两轮零缺陷 · 独立审计 `ZERO_ISSUES` |
| **v1.3.5** | `1.3.5+10` | 已完成 | 新增直连正序源「3Q读书网」、受控 3xx 重定向、废弃内置源事务清理、两级纯函数聚合与跨简繁/中阿章号换源对齐 | `210/210` 测试 · `0` analyze issues · `234` 文件最大 `348` 行 · K60 两轮零缺陷 · 独立审计 `ZERO_ISSUES` |
| **v1.3.6** | `1.3.6+11` | 已完成 | 新增真机直连正序全本源「抖音小说」「手机小说」（正序精选增至 3 组 / 总计 15 组）与全链路占位封面自愈清洗 | `212/212` 测试 · `0` analyze issues · `234` 文件最大 `348` 行 · K60 真机零缺陷 · 独立审计 `ZERO_ISSUES` |
| **v1.3.7** | `1.3.7+12` | 已完成 | 彻底清除正文单/双转义样式噪声标记（如 `&lt;b&gt;in&lt;/b&gt;`）并支持老缓存无损自愈与括号重复章名去重 | `213/213` 测试 · `0` analyze issues · `234` 文件最大 `348` 行 · K60 真机零缺陷 · 独立审计 `ZERO_ISSUES` |
| **v1.3.8** | `1.3.8+13` | 已完成 | 智能缺章检测与多源一键自动补全（DB v6、`BookStorageLock` 串行锁、跨源阅读/缓存/听书/追更全打通） | `229/229` 测试 · `0` analyze issues · `246` 文件最大 `349` 行 · K60 两轮零缺陷 · 四轮独立审计 `ZERO_ISSUES` |

---

## 分阶段交付明细

### M1 — 基础工程与阅读器骨架 (`b8465dd`)
- **提交信息**：`feat(infra): 初始化「阅微（Yuewei）」M1 工程、QQ阅读级五模式翻页与书籍详情全链路`
- **核心成果**：
  - 建立基于 Flutter + Riverpod + GoRouter + Drift 的 Clean Architecture 工程骨架，彻底裁切冗余桌面/Web/鸿蒙目录。
  - 实现 **Modern Soft UI v4** 视觉令牌系统：4 大静谧意境（苍岚烟雨、暮色暖珀、紫陌幽兰、极夜星芒）× 昼/夜共 **8 套主题**，搭配 5 款 WCAG 护眼阅读纸感色板。
  - 打通 **5 组初始内置书源** 并发搜索与详情页污损元数据自动清洗自愈链路。
  - 完成自研字符级分页引擎与 QQ 阅读级 **5 模式翻页**（仿真 `curl` / 覆盖 `cover` / 平移 `slide` / 上下 `scroll` / 无动画 `none`）。

### M2 — 本地导入、Wi-Fi 传书与书内检索 (`dc8469f`)
- **提交信息**：`feat(shelf): 完成 M2 本地 TXT/EPUB 导入、Wi-Fi 传书、书签与书内全文搜索`
- **核心成果**：
  - 实现本地 `.txt` / `.epub` 文件解析导入（自动适配 UTF-8/GBK 等编码与章节识别）。
  - 内置 `18680` 端口局域网轻量 HTTP Wi-Fi 传书服务端（支持同局域网浏览器无线推送 `.txt` / `.epub` 电子书与 `.json` 书源）。
  - 升级 Drift 数据库至 `schemaVersion = 3`，新增 `Bookmarks` 书签表与 `hasUnreadUpdate` 追更标记，上线书签增删跳转与书内全文检索功能。
- **实测指标**：
  - 单元测试：`48/48` 全部通过。
  - 真机验证：完成三轮真机端到端回归闭环。

### M3 — 原生 TTS、WebDAV 云同步与 12 组书源扩充 (`f1e753e`)
- **提交信息**：`feat(m3): 完成双端 TTS 听书、WebDAV 云同步备份、12 组内置书源扩充与进阶管理`
- **核心成果**：
  - **双端原生 TTS 听书**：Android `TextToSpeech` 与 iOS `AVSpeechSynthesizer` 接入统一 `HostBridge`；支持段级推进、跨章自动续播、5 档倍速（`0.75x ~ 1.75x`）持久化与睡眠定时（15/30/60 分、播完本章）；听书活跃态自动释放物理音量键翻页拦截，还原系统调音体验。
  - **WebDAV 云同步与快照**：实现 `WebdavSyncClient` 与 `BackupSnapshotCodec`，支持 WebDAV 远端同步与本地 JSON 文件导入导出，采用 LWW（Last-Write-Wins）无损合并策略避免新进度回退。
  - **12 组内置书源扩充与管理**：新增并实网校验 7 组书源（总计 12 组全链路 200 OK），划分为「精品主力 / 经典备选 / 精选扩充」3 大分组；补全远程 URL / 粘贴 / 本地文件三合一导入与分组/健康分探活管理。
- **实测门禁与构建指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **107 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 **348 行**，累计 **22,792 行**）。
  - 静态分析：`flutter analyze` **0 issues**。
  - 单元测试：`flutter test` **64/64** 全绿通过。
  - Android Release 产物：`app-release.apk`（`arm64-v8a`）体积 **29,006,919 字节**，SHA-256：`c574c383a438e667af3408161091156c3f0b06da261fbe6f9f400cb1edadf2ee`。
  - 真机 E2E 回归（Redmi K60）：完成三轮真机全链路零缺陷闭环，强杀冷启动耗时 **466ms**，`logcat` 全程零异常。

### M4 — 治理文档、CI/CD 与 iOS 对等核验 (`6f8c79e` / `v1.0.0`)
- **已完成交付**：
  - [x] 重写生产级项目门面 [README.md](README.md)。
  - [x] 建立自包含工程治理三件套：[AGENTS.md](AGENTS.md)、[HANDOFF.md](HANDOFF.md)、[PROGRESS.md](PROGRESS.md)。
  - [x] 构建 GitHub Actions 全自动流水线 [ci.yml](.github/workflows/ci.yml)（代码行数门禁 + 静态分析 + 单元测试 + Android Release APK & SHA-256 + iOS 无签名构建验证 + Tag 自动 Release），Run [`#45515717930`](https://github.com/Kline-x/yuewei-reader/actions/runs/45515717930) 全链路绿灯通过（`lint_and_test` 1m49s、`build_android` 5m33s、`verify_ios` 6m1s）。
  - [x] iOS 端跨平台对等核查与静态/云端构建验证（**0 个 P0/P1 阻塞缺陷**）：
    - `swiftc -parse ios/Runner/AppDelegate.swift` 与 `SceneDelegate.swift` 通过；`iPhoneOS18.5.sdk` / `iPhoneSimulator18.5.sdk`（`arm64-apple-ios15.0`）`swiftc -typecheck` 零错误零警告；云端 `macos-latest` 已跑通 `flutter build ios --no-codesign`。
    - `ios/Runner/Info.plist` 已配置 `NSAllowsArbitraryLoads = true` 与 `NSLocalNetworkUsageDescription`，12 组内置书源（含 10 组 `http://`）与 `com.kline.yuewei/host_bridge` 双端通道（9 个宿主方法与 `AVSpeechSynthesizer` / `UIDocumentPicker`）完全对等。
    - 后续 P2 温和优化备忘（不阻塞编译与主流程）：高倍速 TTS 语速曲线平缓化、`pickLocalBookFile` 临时副本清理、以及面向 Swift 6 严格并发的注解前瞻。
  - [x] 正式发版：推送 `v1.0.0` Tag 触发 GitHub Release 自动附带 `app-release.apk` 与 `.sha256` 校验产物。

### M5 — 全量质量加固与 GitHub Release 应用内在线更新 (`1.0.1+2` / `v1.0.1`)
- **核心交付**：
  - **24 项全链路缺陷清零**：
    - **数据与同步加固**：同源刷新/前部插章经临时中转目录安全迁移磁盘章节缓存，保留既有 `isCached`/`cachedBytes`；Drift 数据库升至 `schemaVersion = 4` 新增 `idx_bookmarks_book_id` 与 `idx_reading_sessions_date_key` 索引并修复跨午夜计时；`WebdavSyncClient` 支持非 GET 最多 5 跳重定向（跨主机/HTTPS 降级自动剥离凭证）、`If-Match` ETag 乐观并发控制与上传前先拉取 LWW 无损合并；本地导入书隔离清理、封面 `local_cover://` 相对路径兼容与 `DownloadManager` 世代守卫。
    - **网络解码、书源引擎与安全传书**：`RuleEvaluator` 与 `ContentPipeline` 优先剥离 `<script>/<style>/<noscript>` 并修正 HTML 实体解码顺序，新增 `##regex##replacement` 与 `||` 备选回退；目录（`<= 30` 页）与正文（`<= 15` 页）分页防环、GBK POST 安全编码及 302 详情直解；`WifiTransferServer` 移除宽泛 CORS，新增 4 位随机数字配对码鉴权（`?token=` / `x-access-token`）与退页自动停服；补充求书网新版详情页站方 SEO 广告套话净洗规则。
    - **阅读器、TTS 与双端原生防崩**：统一 `TypographyEngine.measureHeadingHeight` 与 `PagePainter` 1:1 实测双行章标题高度彻底消除压字；修复仿真反向回拖反悔误翻页、菜单拦截防穿透与连续滚动调字号零误差重锚定；超长段 TTS 安全切分、暂停冻结睡眠计时、音频焦点/系统来电中断派发 `onTtsError`；iOS `FileHandle.read(upToCount:)` 防 NSException 闪退、新增 `UIBackgroundModes (audio)` 与非对称语速曲线校准。
  - **GitHub Release 应用内在线更新（零新增依赖）**：
    - 新增 `lib/features/update/` 模块实现语义化版本比较、启动静默每日一次节流检查、忽略版本持久化、设置页手动检查入口与 Modern Soft UI v4 风格更新弹窗。
    - 双端 `HostBridge` 对等新增 `installApk` 与 `openExternalUrl`（11 个宿主方法）；Android 端拆分 `NativeAppUpdateHelper.kt`，基于 `FileProvider`（`cache/yuewei_updates/`）与 `REQUEST_INSTALL_PACKAGES` 实现流式下载、SHA-256 校验与系统安装器唤起，iOS 端安全跳转 Release 页面；同步完善 `build.gradle.kts` 与 CI 正式签名支持。
- **实测门禁与构建指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **131 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 **348 行**，累计 **28,165 行**）。
  - 静态分析：`flutter analyze` **0 issues**；`swiftc -parse ios/Runner/AppDelegate.swift` 与 `plutil -lint ios/Runner/Info.plist` 通过。
  - 单元测试：`flutter test` **78/78**（14 个测试文件）全绿通过。
  - Android Release 产物：云端 CI Run [`#45958131223`](https://github.com/Kline-x/yuewei-reader/actions/runs/45958131223) 已启用正式签名 Secrets 构建并发布 `v1.0.1` GitHub Release，`app-release.apk`（`arm64-v8a`，`1.0.1+2`）体积 **29,269,975 字节**，SHA-256：`891c7357302dd3372f5d58ed716ea97f98c3479bc6f060996d377e7caafe0171`，APK 签名证书 SHA-256 指纹：`4d5632e3d50e16383185ff0555723321fa643aa25e6d5da60c44e68b98c92eea`。
  - 真机 E2E 回归（Redmi K60 `22ecd9e7`）：两轮真机扩大范围回归闭环，强杀冷启耗时 **894ms**（预热 **380ms**，二轮 `v1.0.1` **664ms**），求书网刷新净洗简介并保留 `7 / 1654 章 (64.7 KB)` 缓存、设置页展示 `v1.0.1 (2)` 并实网校验最新、Wi-Fi 传书 401 鉴权与退页自动停服、双行标题与五模式/连续滚动重锚定、TTS 音量键释放全链路实测通过，`logcat` 全程零应用级崩溃与异常。

### M6 — 全局后台听书、双端系统媒控、自定义字体与双页排版 (`1.1.0+3` / `v1.1.0`)
- **核心交付**：
  - **全局悬浮听书胶囊、后台自主跨章与双端系统媒控**：
    - `TtsController` 新增 `detachReader` 实现退出阅读器不断播，新增 `TtsBackgroundChapterLoader` 在脱离阅读器态下优先从磁盘缓存/在线抓包自动跨章加载正文并原子写回 `AppDatabase` 阅读进度；新增 `GlobalTtsMiniCapsule` 悬浮于 `RootShell` 底栏正上方（支持微缩封面/回落耳机图标、呼吸状态点、播停/关闭与回跳自动重连定位，软键盘弹出时纯滑落同步隐藏）。
    - 双端 `HostBridge` 对等新增 `updateMediaSession`、`clearMediaSession` 与 `onMediaCommand`（扩展至 14 项调用方法 + 5 项回调事件）；Android 端新增纯原生 `TtsForegroundService.kt`（`MediaSession` + `Notification.MediaStyle` + `mediaPlayback` 前台服务）并支持 Android 13+ `POST_NOTIFICATIONS` 温和申请；iOS 端接入 `MediaPlayer`（`MPNowPlayingInfoCenter` 与 `MPRemoteCommandCenter`）。
  - **轻量自定义字体与精细排版调控**：
    - 新增 `lib/features/reader/fonts/`（`CustomFontCodec` / `CustomFontManager`）校验 SFNT/OTTO 魔数头与 30MB 上限，基于 Flutter 原生 `FontLoader` 启动预加载并支持 `.ttf`/`.otf` 本机选择（双端 `pickFontFile`）与局域网 Wi-Fi 传字体（`WifiTransferServer` 沿用 4 位配对码鉴权）。
    - `ReaderTypographySheet` 拆分出 `ReaderTypographySliders` 与 `ReaderFontSheet`，支持段距（`8~28px`）、页边距（`12~40px`）、字距（`0~2px`）、首行 2 字缩进开关、版式选择（自动/单页/双页）与「重置默认排版」。
  - **平板/折叠屏自适应双页书本排版**：
    - 新增 `DualPageComposer` 与 `DualPagePainter`（含折叠屏竖向铰链避让 `spineWidth` 计算、步进 2 对开配对与中缝书脊内凹渐变阴影、`PageTurnMode.curl` 平滑降级 `cover` 翻页及按字符偏移重锚定）。
  - **P1/P2 收尾加固**：
    - `SoftSpacing.bottomClearance(hasTtsCapsule:)` 为「设置」「书架」「探索」与撤销条动态追加 `80dp` 净空消除胶囊遮挡；消除 `RootShell` 与 `GlobalTtsMiniCapsule` 包裹 `BackdropFilter` 的透明度节点，彻底清零 Flutter 3.47 Impeller `SetInheritedOpacity` 验证日志。
- **实测门禁与构建指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **145 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 **349 行**，累计 **32,739 行**）。
  - 静态分析：`flutter analyze` **0 issues**；`swiftc -parse ios/Runner/AppDelegate.swift` 与 `plutil -lint ios/Runner/Info.plist` 通过。
  - 单元测试：`flutter test` **101/101**（19 个测试文件）全绿通过。
  - 正式签名 Android 产物：`app-release.apk`（`arm64-v8a`，`1.1.0+3`）体积 **29,352,387 字节**，SHA-256：`5dcd57b7d2171b791076f7c5660ecf4571ed1a8a06182645d364dbdb3076defa`，`apksigner` 证书指纹：`4d5632e3d50e16383185ff0555723321fa643aa25e6d5da60c44e68b98c92eea`。
  - 真机 E2E 回归（Redmi K60 `22ecd9e7`）：两轮真机扩大范围回归零缺陷闭环，正式签名自覆盖升级成功、强杀冷启 **1000ms**；实测局域网 4 位配对码传字体/小说与 401/400 拦截及退页停服、精细滑杆与字体实时切换/删除回落、横屏双页对开步进 2 与奇数末页跨章对齐、全局悬浮胶囊后台自动跨章（本地 3 章/6 章）与通知栏媒控卡片联动、`v1.1.0 (3)` 净空抬升后设置「检查应用更新」完整露出实网校验最新与书架撤销条抬升零遮挡、`POST_NOTIFICATIONS` 温和申请及 `logcat` 彻底清零 `SetInheritedOpacity` 与零异常崩溃。

### M7 — 划线批注笔记导出、书架分组批量、心流统计与冷启动静默追更 (`1.2.0+4` / `v1.2.0`)
- **核心交付**：
  - **数据库 Schema `v5`、Sync 快照 `v2` 与换源批注重映射**：
    - Drift 数据库升至 `schemaVersion = 5`（`db_migrations.dart` 渐进式幂等迁移 `v1~v4 -> v5`），新增 `Annotations` 与 `ShelfGroups` 表并在 `Books` 新增 `groupId`；拆分独立 `AnnotationDaoExt`、`ShelfGroupDaoExt`、`ReadingStatsDaoExt` 扩展。
    - `BackupSnapshotCodec.currentVersion` 升至 `2`，支持 `annotations`、`shelfGroups`（含 `isDeleted` 墓碑传播）与 `books.groupId` LWW 合并并 100% 向下兼容 `v1` 快照；`ShelfSourceSwitcher` 在换源同一事务内按章标题规范化匹配重映射未删除书签与批注，越界安全 `clamp` 兜底。
  - **正文选词、4 色 × 3 样式划线批注与结构化 Markdown 导出**：
    - `ReaderTextHitTester` 与 `ScrollTextHitTester` 打通单页、横屏双页对开与连续滚动三种阅读模式精准字符坐标命中、选区矩形计算及左右 44dp 水滴手柄微调；选区/弹窗激活态自动暂停音量键翻页拦截。
    - `ReaderAnnotationPainter` 统一绘制 4 色（琥珀金/青翠绿/绯红/靛青）× 3 样式（高光/直线/波浪），短按已划线区域支持改色、改样式、编辑批注与软删除；「书签 | 划线笔记」双页签抽屉支持按章跳转定位，并经 `AnnotationMarkdownExporter` 与 `HostBridge.exportTextFile`（Android 原生支持 `.md -> text/markdown`）导出结构化 Markdown 笔记。
  - **书架自定义分组、长按多选批量操作与心流统计洞察中心 (`/stats`)**：
    - 书架新增水平分组胶囊栏与分组管理抽屉（新建/重命名/上移下移排序/删组不删书并自动回退「全部」），长按进入多选模式并禁用左滑，底部批量操作栏支持移动分组、智能置顶、批量缓存最新 3 章与移出书架，基于 `SoftSpacing.bottomClearance` 与悬浮听书胶囊及底栏三层共存零重叠。
    - 新增 `lib/features/stats/` 纯手绘心流统计引擎与 `/stats` 路由页面（总时长/连续打卡/90 天热力格子/24 小时心流时段柱图/藏书 Top 10 榜），串联书架 Bento「今日心流」与设置页「累计阅读」直达入口，并拦截已移出书架的「未知书籍」误跳报错。
  - **冷启动节流静默追更与 Wi-Fi 预缓调度器**：
    - 新增 `ShelfAutoUpdateScheduler`（纯 Dart `NetworkInterface.list()` Wi-Fi 探测 + 6/12/24h 持久化冷却节流 + 启动 4 秒可取消定时器 + 发现更新仅 Wi-Fi 静默预缓最新 3 章），并在设置页落地 `SettingsAutoUpdateCard`。
- **实测门禁与构建指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **180 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 **348 行**，累计 **42,066 行**）。
  - 静态分析：`flutter analyze` **0 issues**；`swiftc -parse ios/Runner/AppDelegate.swift` 与 `plutil -lint ios/Runner/Info.plist` 通过。
  - 单元测试：`flutter test` **135/135**（`29` 个测试文件）全绿通过。
  - 正式签名 Android 产物：`app-release.apk`（`arm64-v8a`，`1.2.0+4`）体积 **29,747,443 字节**（29.7 MB），SHA-256：`198da9659746f35148b66a907696007d6cc199d66368e16ae070e834451d9593`，`apksigner` 证书指纹：`4d5632e3d50e16383185ff0555723321fa643aa25e6d5da60c44e68b98c92eea`。
  - 真机 E2E 回归（Redmi K60 `22ecd9e7`）：两轮覆盖升级实测闭环零缺陷。首轮从 `v1.1.0 (3)` 直接 `adb install -r` 覆盖验证 DB `v4 -> v5` 无损热迁移（旧书/进度/心流时长/12 源完好），强杀冷启 **863ms**，实测冷启动静默追更节流、分组多选三层胶囊净空、`/stats` 热力图与柱图互动、三模式长按选词/音量键保护/4×3 划线批注/跨章跳转、`v2` 快照导出与《斗破苍穹》换源批注重映射，并排查记录 5 项改进问题；二轮升版 `1.2.0+4` 原位覆盖（冷启 **907ms**）专项复验 5 项统一修复全部达标（SAF 落盘纯粹 `.md` 后缀、暗色划线笔记当前章柔边与高对比度、`/stats` 离架「未知书籍」柔和提示拦截、同步页 `v2` 全范围文案、分页水滴手柄紧致不压字头），设置页展示 `v1.2.0 (4)` 实网校验「已是最新版本 (v1.2.0)」，`logcat` 全程零应用异常崩溃、无 Overflow 与 `SetInheritedOpacity`。

### M8 — 书摘分享图、跨书笔记中心、简繁净化、EPUB 图文、TXT 自定义分章/封面与 WebDAV 自动同步 (`1.3.0+5` / `v1.3.0`)
- **核心交付**：
  - **双端宿主媒体与文件通道扩充（14 项调用 -> 17 项对齐）**：
    - `HostBridge` 新增 `pickImageFile()`、`exportBinaryFile(...)` 与 `shareBinaryFile(...)`；Android 端新增 `NativeMediaHelper.kt`（SAF `image/*` 限流 `<= 25MB` 选图、`ACTION_CREATE_DOCUMENT` 二进制导出与 `cache/yuewei_shares/` `FileProvider` 分享）及 `MainActivity.kt` 三方互斥锁；iOS 端接入 `PhotosUI` `PHPickerViewController`、`UIDocumentPickerViewController` 导出与 `UIActivityViewController` 分享（含 iPad `popoverPresentationController` 锚点配置）。
  - **精美书摘分享卡片与跨书笔记中心 (`/notes`)**：
    - 新增 `QuoteCardTemplate`（宣纸墨韵 / 暮色暖珀 / 林间青苔 / 极夜星芒 4 套纸感意境模板）与 `QuoteCardPreviewSheet`（`RepaintBoundary` `pixelRatio: 3.0` 离屏抓取 PNG 导出与系统分享），无缝衔接阅读器选区悬浮条与批注详情卡。
    - `AnnotationDaoExt` 新增 `watchAllAnnotationsWithBook` / `getAllAnnotationsWithBook`，`AnnotationMarkdownExporter` 新增 `exportMultiBook` 多书汇总导出；新增 `/notes` 路由与 `AllNotesPage`（支持实时搜词、4 色过滤、跳回在架书籍正文精确定位、离架「离架藏书」徽标与温和拦截、软删除撤销及 `.md` 全量导出），串联 `/stats` 顶部入口与设置页 `SettingsRealtimeStatsRow` 引导卡片。
  - **零偏移 1:1 简繁转换与非破坏性正文净化引擎**：
    - 新增 `ChineseVariantTable` / `ChineseVariantConverter`（2,609 字 `s2t` + 2,912 字 `t2s`，保护 `[[yw_img:...]]` 图像协议零偏移且万字转换稳态 `< 1ms`）与 `PurgeRuleRepository` / `PurgeRuleEngine`（内置求票/网址/站点水印模板、ReDoS 安全静态校验、全局与单书作用域、非破坏性加载应用及 Sync `v2` 条级 LWW 无损合并），并接入 `ReaderTypographySheet` 与 `ReaderPurgeRulesSheet`。
  - **EPUB 图文混排渲染、全屏赏图与 TXT 自定义分章/重分章及全站封面**：
    - 新增 `ChapterMediaProtocol`（`[[yw_img:file|WxH|alt]]`）、`ImageDimensionProbe`、`ChapterAssetStore`（沙盒 `assets/` 目录）、`EpubIllustrationExtractor`（支持 `img[src]` 及 SVG `<image>` 并完整保留纯插图章节）、`ReaderImageCache`（LRU 上限 16 张 `ui.Image`）及 `ReaderImageViewerSheet`（`InteractiveViewer` 双指缩放）；单页、横屏双页（整图高度不足自动推入下一页不腰斩）与连续滚动三模式均支持高清插图渲染与点图放大，`TtsTextChunker` 自动跳过插图标记。
    - 新增 `TxtSplitPreviewEngine`、`TxtSplitRuleSheet`、`ResplitTextCorpus` 与 `LocalResplitRemapper`，支持导入前/详情页预设与自定义正则分章预览（前 20 章）、按字数切分，并在同一事务内按全文字符与锚点智能重算阅读进度、书签与未删除批注偏移；书架长按抽屉与书籍详情页全站接入自定义更换/还原封面与 EPUB 重新解析插图。
  - **WebDAV 无感自动同步调度**：
    - 新增 `WebdavAutoSyncScheduler` 与 `SyncWebdavAutoSection`（默认关闭，冷启动 6 秒延迟合并拉取 + 阅读器退出 1.5 秒防抖 pre-merge 上传、`5/15/30/60 分钟` 冷却节流、仅 Wi-Fi 开关与互斥锁保护），并在 `YueweiApp` 与 `ReaderPage` 生命周期安全接入。
- **实测门禁与构建指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **214 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 **348 行**，累计 **52,142 行**）。
  - 静态分析：`flutter analyze` **0 issues**；`swiftc -parse ios/Runner/AppDelegate.swift` 与 `plutil -lint ios/Runner/Info.plist` 通过。
  - 单元测试：`flutter test` **176/176**（`38` 个测试文件）全绿通过。
  - 正式签名 Android 产物：`app-release.apk`（`arm64-v8a`，`1.3.0+5`）体积 **30,142,423 字节**（30.1 MB），SHA-256：`9f488d458e5187eea66b0519d3630035356e7740f501d3983bc8ed139011e997`，`apksigner` 证书指纹：`4d5632e3d50e16383185ff0555723321fa643aa25e6d5da60c44e68b98c92eea`。
  - 真机 E2E 回归（Redmi K60 `22ecd9e7`）：两轮覆盖升级实测闭环零缺陷。首轮从 `v1.2.0 (4)` 直接覆盖升级（冷启 **886ms**），全链路实测简繁零偏移、ReDoS 拦阻、仅本书净化非破坏性恢复、书摘图 4 模板 SAF 导出 PNG（`173,680 字节`）与系统分享、`/notes` 搜索/过滤/跨书导出 `.md` 与跳回定位、EPUB 单页/横屏双页整图推页/连续滚动/全屏缩放赏图/TTS 跳图、TXT 自定义分章/重分章与全站换肤封面，排查记录 1 项 P1（TXT 重分章批注偏移未随全文重算）与 3 项 P2 体验样式问题；二轮升版 `1.3.0+5` 原位覆盖（冷启 **696ms**）专项复验 4 项统一修复全部达标（TXT 6 章合并 1 节再切回 6 章往返高亮「袅袅」与书签进度 100% 精准无偏移、WebDAV 提示条浅底对比度锐利单行与子开关灰显禁用、`TxtSplitRuleSheet` `ChoiceChip` 勾选色与高亮边框修复、`/notes` 撤销条取消虚假悬空净空），设置页展示 `v1.3.0 (5)`，`logcat` 全程零应用异常崩溃、零 Overflow 与零 `SetInheritedOpacity`。

### v1.3.1 迭代 — 在线更新多节点分片加速与 Wi-Fi 后台静默更新 (1.3.1+6 / v1.3.1)
- **核心交付**：
  - **双通道免 API 限流版本竞速与 Web DOM 直连修复**：
    - `UpdateReleaseResolver` 并发竞速 GitHub 官方 API 与免限流 Web `releases/latest` 302 + `expanded_assets` + `<tag>` 页；修复 `_fetchHtmlWithFallback` 前置 404 代理拖慢及 `parseExpandedAssetsHtml` 未能向上穿透 `li > div > span > a` 结构的问题（向上最多查找 4 层定位最近 `li` 容器并匹配 `clipboard-copy [value^="sha256:"]` 内嵌摘要与右侧体积）。
    - 实网基准（`v1.3.0`）：双通道竞速 **`779 ms`**，纯 Web 直连 **`1,414 ms`**，较此前 ~9.1s 提速约 **6~11 倍**。
  - **多节点延迟竞速 + 6 线程 HTTP Range 分片并发下载**：
    - 新增 `UpdateMirrorProber`（并发 `Range: bytes=0-0` 测速 `主站加速`/`香港节点`/`CDN 节点`/`EdgeOne`/`官方直连` 5 节点并按延迟动态排序）与 `ChunkedApkDownloader`（`>= 512KB` 包体自动开启 **6 线程** Range 并发分片下载、单分片异常跨节点自动切线重拉、100ms 滑动窗口速率平滑及零残留取消清理）。
    - 实网基准（`v1.3.0` `30,142,423` 字节 APK）：6 线程分片下载耗时 **`7,754 ms`**，峰值速率 **`11.02 MB/s`**（`主站加速 · 6线程`）。
  - **Wi-Fi 后台静默更新调度、本地 SHA-256 秒复用与 UI 抽离**：
    - 显式声明 `crypto: ^3.0.6` 依赖，新增 `AppUpdateCacheHelper` 与 `AppUpdateService.findCachedVerifiedApk` / `downloadAndInstallApk(..., installAfterDownload:)`：支持流式 `crypto.sha256` 校验（以真实 SHA-256 兼容 Web 约数 MB 近似体积差异，篡改立即删包返回 `HASH_MISMATCH`）与 `DOWNLOADED_READY` / `CACHED_READY` 秒复用（实网复检耗时 **`1,845 ms`** 命中复用）。
    - 新增 `AppUpdateBackgroundManager` 并在 `AppUpdateController` 与 `YueweiApp` 接入全局后台单任务锁、**Wi-Fi 自动后台更新**偏好开关（`update_wifi_auto_download`，默认开启）及离线缓存识别；新增设置页独立卡片 `SettingsAppUpdateCard` 与 `AppUpdateDialog`「后台下载」切后台不断连 / 就绪秒装交互。
- **实测门禁与真机验收指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **222 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 **348 行**，累计 **54,422 行**）。
  - 静态分析：`flutter analyze` **0 issues**。
  - 单元测试：`flutter test` **186/186**（`40` 个测试文件，含新增 `app_update_acceleration_test.dart` 与 `app_update_background_test.dart`）全绿通过。
  - 真机 E2E 回归（Redmi K60 `22ecd9e7`）：Release APK（`78.2 MB`）安装与冷启零崩溃；实测设置页 `SettingsAppUpdateCard` 渲染与对齐正常、「Wi-Fi 自动后台更新」开关持久化（关闭 -> `force-stop` 重启复核仍为关闭 -> 恢复开启）、点击「检查应用更新」约 `1.6s` 弹出「已是最新版本 (v1.3.0)」，并扩大排查「立即检查追更」及书架阅读往返全链路，`adb logcat -d -s flutter AndroidRuntime` 全程零异常崩溃。

### v1.3.2 迭代 — 笔趣阁ZWX 分页修复与标准月历心流热力图重构 (`1.3.2+7` / `v1.3.2`)
- **核心交付**：
  - **「笔趣阁ZWX」多页目录与正文分页全量抓取及残缺缓存重抓**：
    - `BuiltinSources` 为 `builtin_biqugezwx` 补充 `toc.nextPageUrl`（`#pages a.gr:contains(下一页)`）与 `chapter.nextPageUrl`（`div.prenext a:contains(下一页)`）；`RuleEvaluator.resolveUrl` 拦截 `#` 锚点及 `javascript:` 伪协议防止无效循环翻页。
    - `SourceCrawlerHelpers.fetchPageWithRetry` 与 `SourceCrawlerService` 为目录/正文后续分页接入瞬态重试（正文后续分页 `maxRetries = 2`），耗时失败直接向上抛出异常、拒绝将半章残缺内容写入缓存；打通 `ReaderChapterLoader(..., forceRefresh: true)` 与 `ReaderDownloadSheet` 底部「重抓当前章（刷新完整内容）」快捷刷新按钮。
  - **心流阅读洞察 (`/stats`) 标准月历热力图重构与图表对齐**：
    - 抽出 `reading_heatmap_painter.dart` 并重构 `ReadingHeatmapWidget`，实现 `周一`~`周日` 全部 7 列周表头、真实自然日对齐、窗口外纯数字无框占位、唯一选中高亮框与「今日」右上角圆点角标；顶部新增可点击「近 90 天趋势迷你柱带」（低透明柔光高亮带 + `0.8px` 细描边）及可点击月份胶囊栏（`9月`..`12月 · X天`）。
    - 修复 `ReadingHourlyChart` 顶部 `Wrap` 全宽对齐使「黄金时段」贴齐右边缘，并在 `ReadingStatsPage` 的 `ListView` 接入 `scrollCacheExtent: const ScrollCacheExtent.pixels(600.0)`。
- **实测门禁与真机验收指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **224 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 **348 行**，累计 **54,944 行**）。
  - 静态分析：`flutter analyze` **0 issues**。
  - 单元测试：`flutter test` **189/189**（`41` 个测试文件，含新增 `biqugezwx_pagination_and_retry_test.dart` 与更新后的 `reading_stats_test.dart`）全绿通过。
  - 真机 E2E 回归（Redmi K60 `22ecd9e7`）：`arm64-v8a` Release APK（`30,273,863` 字节 / `30.3 MB`）安装与冷启零崩溃；实测「笔趣阁ZWX」完整多页章节正文与「重抓当前章」、`/stats` 暗黑极夜与浅色纸感双主题 90 天趋势带/月份胶囊切换/单日点选与「今日」右上角标零贴边重叠、24 小时心流时段点击及离架书拦截，两轮真机排查收敛后 `adb logcat` 全程零异常崩溃。

### v1.3.3 迭代 — 更新缓存版本隔离、强制 SHA-256 校验与发版流水线加固 (`1.3.3+8` / `v1.3.3`)
- **核心交付**：
  - **根治跨版本缓存错装旧包漏洞**：
    - `AppUpdateCacheHelper.resolveApkFileName` 强制拼入版本前缀（`v<version>-<apkFileName>`），彻底隔离跨版本本地安装包缓存，防止同名资产（`app-release.apk`）冲突误读。
    - `AppReleaseInfo.fromGitHubJson` 补齐解析 GitHub Release API 资产自带 `digest`（`sha256:`）摘要写入 `inlineSha256`。
    - `AppUpdateCacheHelper.findCachedVerifiedApk` 废除无 SHA-256 仅凭 `±128 KB` 字节容差或 `>= 1MB` 猜对复用旧缓存的逻辑，改为无有效 64 位 SHA-256 严禁免检命中；`AppUpdateService.findCachedVerifiedApk` 对已有版本化缓存但缺失 `inlineSha256` 的场景先联网拉取 `.sha256` 校对哈希；`AppUpdateBackgroundManager._tryUseExistingReady` 强制拦截 `readyExpectedSha256` 为空的旧就绪状态。
  - **版本化构建产物与 CI 防卡死加固**：
    - `.github/workflows/ci.yml` 将构建产出及 Tag Release 资产按版本号命名为 `yuewei-v<version>-arm64-release.apk` 与 `.sha256`（兼容旧版 `v1.3.1+6` 客户端直接绕过本地陈旧裸名缓存在线升级），并解除 `release` 任务对 `verify_ios` 的前置阻塞。
- **实测门禁与构建指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **224 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 **348 行**，累计 **54,995 行**）。
  - 静态分析：`flutter analyze` **0 issues**；`swiftc -parse ios/Runner/AppDelegate.swift` 通过。
  - 单元测试：`flutter test` **190/190**（`41` 个测试文件，新增版本隔离与拒绝无 SHA-256 模糊命中测试）全绿通过。

### v1.3.4 迭代 — 阅读器目录零漂移定位、中阿数字高亮搜索与顶栏返回修复 (`1.3.4+9` / `v1.3.4`)
- **核心交付**：
  - **目录文本规范化与搜索引擎**：新增 `catalog_text_normalizer.dart`（全半角/NBSP、简体、小写归一化及 UTF-16 起止坐标映射，严格状态机解析中文数字）与 `catalog_search_helper.dart`（`norm`/`compact` 双视图提取主/次章号、前导零归一、精准章号置顶分层排序与原标题精确高亮）。
  - **目录抽屉零漂移居中定位与键盘复校**：重构 `ReaderCatalogSheet` 为固定行高 `rowExtent = 52.0` 的 `ListView.builder`，实现打开/倒序视口居中、搜索自动归零顶部、清空回定位、过滤态准星一键清空并居中、软键盘 `viewInsets` 收起复校（手动拖拽让权）及精简占位文案 `搜索章节名或章号…`。
  - **跨章竞态、索引契约与顶栏返回修复**：`ReaderPage` 显式设置 `Scaffold.resizeToAvoidBottomInset: false`，收紧 `_locateReader` 连续滚动 `sameChapterInBlocks` 与重载竞态守卫，解耦 `_jumpToBookmark`（列表下标）与 `_jumpToSearchHit`/`_jumpToChapterFromCatalog`（映射非连续数据库键）；双页切章及 `handleScrollChapterProgress` 统一接入 `DualPageComposer.normalizeLeftPageIndex` 与 `loading` 守卫；`ReaderContinuousScrollView.initState` 及首帧进度估算保留非首块跳转目标；顶栏 `onBack` 改为直退路由（保留 `PopScope` 对系统物理返回键/侧滑优先收起选区与菜单语义）。
  - **书内全文搜索偏移一致性对齐**：拆分 `in_book_search_engine.dart` 并由 `reader_in_book_search_sheet.dart` 导出，移除不安全原文剪枝漏召回、实现逐字符小写 UTF-16 映射防 `'İ'` 类变长字符越界、`PurgeRuleEngine` 与搜索统一复用 `chapter_media_protocol.isImageTokenParagraph`、对齐活跃净化规则与简繁转换、修复分批 `onProgress` 去重及加载异常不固化空缓存。
- **实测门禁与真机验收指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **229 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 `test/tts_engine_test.dart` **348 行**，累计 **56,699 行**）。
  - 静态分析：`flutter analyze` **0 issues**。
  - 单元测试：`flutter test --timeout 120s` **199/199**（新增 `reader_catalog_search_and_locate_test.dart` 与 `reader_in_book_search_and_scroll_locate_test.dart`）全绿通过。
  - 独立高阶只读审计：4 轮隔离逐行复审最终签发 **`ZERO_ISSUES`**。
  - 真机 E2E 回归（Redmi K60 `22ecd9e7`）：两轮 Release 签名包覆盖安装实测通过；首轮验证本地书（6 章）及真实在线超长篇 `斗破苍穹`（`1663` 章，未加入书架）打开/键盘收起/倒序下第 800 章均 **0 像素**垂直居中误差、搜索归零置顶高亮与跳章自动收起菜单；二轮（`arm64-v8a` Release `30.3 MB`）验证 `搜索章节名或章号…` 无截断及菜单展开态点击顶栏返回箭头一步直退书架，`adb logcat` 全程零应用崩溃与零异常。

### v1.3.5 迭代 — 新增直连正序全本源「3Q读书网」与重定向/聚合/换源全链路加固 (`1.3.5+10` / `v1.3.5`)
- **核心交付**：
  - **新增真机直连正序全本源「3Q读书网」**：新增 `builtin_sources_verified.dart`（`builtin_3qdu`，`https://www.3qdu.org`，`sk.3qdu.org` 同源主站，Tengine 直连零 Cloudflare，GBK POST 搜索、`.muluxiala` 分页目录、`.nrset` 正文多页拼接），纳入 `BuiltinSources.all`（共 13 组），解决《密教家族到神国王朝》第 226 章《白骨之谷》及后续章节在旧源中段落乱序问题。
  - **受控 3xx 重定向与安全防泄漏**：`AppHttpClient.fetchText` 显式禁用底层自动跟跳并由受控 5 跳循环统一接管（仅跟随 `{301, 302, 303, 307, 308}`、`301/302/303` POST 转 GET、`307/308` 禁止跨源重发 POST 请求体、严格 `http/https` 白名单与 `try/catch` 解析、`HTTPS→HTTP` 剥离与跨源缩减 `Referer`、片段归一防环），`receiveTimeout` 调整为 `12s` 增强动态检索韧性。
  - **废弃内置源原子清理与两级纯函数搜索聚合**：`SourceRepository.ensureBuiltinSourcesSeeded` 整段纳入 `db.transaction`，仅查 `books.sourceId` 去重列并在删除时加 `isBuiltin = true` 双重守卫；新增 `BookMatchAggregator.aggregate` 两级映射（`cleanTitle -> cleanAuthor -> sourceId`），彻底消除分隔符前缀碰撞、多作者抢吞匿名源与到达顺序敏感。
  - **换源并发去重、详情作者二次校验与跨简繁/中阿章号重映射**：拆分 `reader_source_match_helper.dart` 拦截空书名与 `< 4` 字短书名误匹配、`ReaderSourceSheet` 增加 `attemptedUrls` 与写前二次 `sourceId` 去重、拉取详情后二次核验真实作者并回填匿名作者、`Completer` 显式收敛防挂起；拆分 `chapter_remap_helper.dart`（由 `annotation_dao.dart` 导出兼容），支持全角数字、简体归一、中文/阿拉伯章号对齐及前导卷号/短标题防劫持。
- **实测门禁与真机验收指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **234 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 `test/tts_engine_test.dart` **348 行**，累计 **57,786 行**）。
  - 静态分析：`flutter analyze` **0 issues**。
  - 单元测试：`flutter test -j 2 --timeout=90s` **210/210**（新增 `verified_sources_and_variant_switch_test.dart` 与 `audit_hardening_regression_test.dart`）全绿通过。
  - 独立高阶只读审计：2 轮隔离深度复审（全量修复首轮 8 项 P1 与 8 项 P2）最终签发 **`ZERO_ISSUES`**。
  - 真机 E2E 回归（Redmi K60 `22ecd9e7`）：两轮 `arm64-v8a` Release APK（`30.3 MB`）覆盖安装实测通过；验证书源生态管理自动清理废弃源为 `全部 (13)`、`3Q读书网` 绿灯直连 `722ms`、探索页聚合搜索归并、详情页与阅读器换源首位/前列探出 `3Q读书网 (175ms~185ms · 共 549 章)`、第 226 章《白骨之谷》（12 页）与第 227 章《迷雾杀局》（10 页）纯简体正序连贯、以及 `3Q读书网 ↔ 求书网/去读书网` 双向跨中阿章号精准重映射，`adb logcat` 全程零应用崩溃。

### v1.3.6 迭代 — 正序精选扩充（「抖音小说」「手机小说」）与全链路占位封面自愈清洗 (`1.3.6+11` / `v1.3.6`)
- **核心交付**：
  - **新增 2 组真机直连正序全本源**（[builtin_sources_verified.dart](lib/features/sources/data/builtin_sources_verified.dart)、[builtin_sources.dart](lib/features/sources/data/builtin_sources.dart)）：
    - **抖音小说**（`builtin_douyinxs`，`https://www.douyinxs.com`，UTF-8，Tengine 直连）：POST `/search/` 自带作者与最新章、6 页全本目录（`@xpath://div[@id="list"]/dl/dt[2]/following-sibling::dd/a || #list dd a` 精准跳过顶部 12 条倒序最新章并兼顾单 `<dt>` 页回退）、`.bottem1 a#next:contains(下一页)` 正文多页拼接，全字数热门书与《密教家族到神国王朝》548 章全本正序秒出。
    - **手机小说**（`builtin_shoujix`，`https://www.shoujix.com`，GBK，Tengine 直连）：POST `/search/`（5 字及以上书名秒出）、7 页全本目录与同款 XPath 双 `<dt>`/单 `<dt>` 回退及正文分页，548 章全本纯简体正序。
    - 「正序精选」分组扩展至 **3 组**（3Q读书网 / 抖音小说 / 手机小说），全仓内置书源共计 **15 组**。
  - **全链路站方占位封面清洗与旧书自愈**：`BookMetadataSanitizer.sanitizeCoverUrl` 拦截 `no[-_]?cover` / `default[-_]?cover` / `no[-_]?img` / `no[-_]?pic` 等占位图且不误伤 `monocover.jpg`/`nocover2.jpg`；贯穿 `SourceCrawlerService`、`SourceCrawlerHelpers`（先洗主封面再回退 `og:image`）、`AggregatedBookMatch.bestCoverUrl`、`BookDetailLoader` 与 `ShelfRepository.ensureBookWithChapters`，彻底防止占位图覆盖真封面并自愈存量旧书记录。
- **实测门禁与真机验收指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **234 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 `test/tts_engine_test.dart` **348 行**，累计 **58,073 行**）。
  - 静态分析：`flutter analyze` **0 issues**。
  - 单元测试：`flutter test -j 2 --timeout=90s` **212/212** 全绿通过。
  - 独立高阶只读审计：两轮逐行复审（全量闭环 4 项 P2）最终签发 **`ZERO_ISSUES`**。
  - 真机 E2E 回归（Redmi K60 `22ecd9e7`）：`arm64-v8a` Release APK（`30.3 MB`）覆盖安装实测通过；验证书源管理 `全部 (15)` 与 `正序精选 (3)` 全部绿灯直连（`3Q读书网 714ms` / `抖音小说 961ms` / `手机小说 843ms`）、换源面板首屏同现三源（`176ms`/`280ms`/`352ms` · `549/548/548 章`）、切源至 `手机小说` 与 `抖音小说` 均保留高清原封面不被 `nocover.jpg` 破坏、第 226 章《白骨之谷》（12 页）纯简体正序无广告，`adb logcat` 全程零崩溃。

### v1.3.7 迭代 — 正文单/双转义样式噪声标记双层净洗与老缓存无损自愈 (`1.3.7+12` / `v1.3.7`)
- **核心交付**：
  - **正文管道转义样式噪声双层净洗**：`ContentPipeline.stripEscapedInlineMarkup` 引入不跨 `<`/`>`/`&lt;`/`&gt;`/`&amp;lt;`/`&amp;gt;` 的有界懒惰正则并最多 3 轮嵌套收敛，彻底剔除 `抖音小说`、`3Q读书网`、`手机小说` 等站方章首残留的单/双转义短样式噪声标记（如 `&amp;lt;b&amp;gt;in&amp;lt;/b&amp;gt;`、`&lt;b&gt;in&lt;/b&gt;`、`<b>in</b>`）及多层空壳，同时保留 `sub`/`sup` 及正常中文与普通尖括号实体；同步接入 `processHtmlToParagraphs`（扩充 `_normalizeTitle` 括号兼容）与 `parseCachedText`（复用 `isImageTokenParagraph` 保护图片令牌，已缓存旧章免重抓即刻自愈，阅读器/书内搜索/TTS 三端同口径）。
- **实测门禁与真机验收指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **234 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 `test/tts_engine_test.dart` **348 行**）。
  - 静态分析：`flutter analyze` **0 issues**。
  - 单元测试：`flutter test -j 2 --timeout=90s` **213/213** 全绿通过。
  - 独立高阶只读审计：两轮复审（全量修复首轮 3 项正则跨界与图片令牌 P1 缺陷）最终签发 **`ZERO_ISSUES`**。
  - 真机 E2E 回归（Redmi K60 `22ecd9e7`）：`arm64-v8a` Release APK（`30.3 MB`）覆盖安装实测通过，验证《密教家族到神国王朝》第 284 章（老缓存免清自愈）与第 279 章开头 `&lt;b&gt;in&lt;/b&gt;` 彻底消除且 `adb logcat` 全程零崩溃。

### v1.3.8 迭代 — 智能缺章检测与多源一键自动补全 (`1.3.8+13` / `v1.3.8`)
- **核心交付**：
  - **数据库 Schema 无损升级 `v5 -> v6`**（[tables.dart](lib/core/database/tables.dart)、[app_database.dart](lib/core/database/app_database.dart)、[db_migrations.dart](lib/core/database/db_migrations.dart)）：`Chapters` 新增可空列 `supplementSourceId` 标记跨源补全章归属，新增 `getChapterAt` 单章主键查询，幂等列检测保障 `v1~v5` 存量库无损升级。
  - **智能缺章检测与多源择优补全引擎**（[chapter_gap_detector.dart](lib/features/reader/domain/chapter_gap_detector.dart)、[chapter_gap_supplement_planner.dart](lib/features/reader/domain/chapter_gap_supplement_planner.dart)、[chapter_gap_supplement_service.dart](lib/features/reader/domain/chapter_gap_supplement_service.dart)、[chapter_gap_supplement_applier.dart](lib/features/reader/domain/chapter_gap_supplement_applier.dart)）：
    - 精准提取中/阿/全角章号（支持 `95.第95章` 点号前缀及 `（求月票！）` 尾部括号放行），抗番外/感言/上中下同号拆分/多卷重置/首章置顶高号/单章孤立错号/大跨度跳号误报；
    - 并发探活其余已启用源（书名初筛 + 详情作者二次校验 + 满覆盖早停 + 可取消定时器强制有界收敛 + 返回不可变快照），剥离纯章号以核心副标题做锚点交叉校验，多源择优拼齐且原主源章节 100% 零破坏保留。
  - **单书串行锁与全链路打通**（[book_storage_lock.dart](lib/core/storage/book_storage_lock.dart)、[reader_chapter_loader.dart](lib/features/reader/engine/reader_chapter_loader.dart)、[download_manager.dart](lib/features/download/download_manager.dart)、[tts_background_chapter_loader.dart](lib/features/tts/tts_background_chapter_loader.dart)、[chapter_cache_migrator.dart](lib/features/shelf/data/chapter_cache_migrator.dart)、[shelf_update_checker.dart](lib/features/shelf/data/shelf_update_checker.dart)、[shelf_repository.dart](lib/features/shelf/data/shelf_repository.dart)、[source_repository.dart](lib/features/sources/data/source_repository.dart)）：
    - 新增按 `bookId` 隔离的 `BookStorageLock`，将目录重排/缓存迁移/事务落库与在线阅读、离线下载、后台听书的写盘统一串行化，配合目录快照一致性校验与写盘前 URL 复核彻底杜绝幽灵脏文件串章；
    - 阅读、离线缓存、后台听书三端统一按 `supplementSourceId ?? book.sourceId` 自动路由抓正文；同源刷新/自动追更通过两轮 URL 优先映射自动保留未补齐的补全章、平滑替换主源官补章并同步原子重映射阅读进度/书签/批注（保护云端首次补拉进度）；废弃内置源清理纳入 `chapters.supplementSourceId` 引用保护。
  - **克制直观的多触点交互**（[reader_catalog_gap_banner.dart](lib/features/reader/presentation/reader_catalog_gap_banner.dart)、[reader_catalog_row_content.dart](lib/features/reader/presentation/reader_catalog_row_content.dart)、[reader_gap_supplement_helper.dart](lib/features/reader/presentation/reader_gap_supplement_helper.dart)、[reader_catalog_sheet.dart](lib/features/reader/presentation/reader_catalog_sheet.dart)、[soft_bottom_sheet.dart](lib/design_system/components/soft_bottom_sheet.dart)）：
    - 详情页目录区、阅读器目录抽屉顶部展示缺章摘要横幅与「一键补全」按钮（已补章显示精巧「补」角标，`DynamicCatalogSheetHost` 严格托管退场动画期间动态副标题生命周期实时刷新总章数）；阅读器菜单展开时紧邻断层自动浮现可关闭轻提示条，底栏目录图标呈现微弱角标点；落库前双端统一停播同书活跃 TTS，换源自动取消在途补全。
- **实测门禁与真机验收指标**：
  - 代码体积门禁：`lib/` 与 `test/` 共 **246 个**非生成 `.dart` 文件，**100% 严格 `<= 350` 行**（单文件最大 `test/chapter_gap_concurrency_test.dart` **349 行**，累计 **61,986 行**）。
  - 静态分析：`flutter analyze` **0 issues**。
  - 单元测试：`flutter test -j 2 --timeout=90s` **229/229**（新增 `chapter_gap_supplement_test.dart`、`chapter_gap_integration_test.dart`、`chapter_gap_concurrency_test.dart`、`chapter_gap_edge_regression_test.dart` 及 `v5 -> v6` 迁移测试）全绿通过。
  - 独立高阶只读审计：4 轮隔离逐行复审（全量修复 3 项 P0、6 项 P1 与 4 项 P2 并发/生命周期/边界隐患）最终签发 **`ZERO_ISSUES`**。
  - 真机 E2E 回归（Redmi K60 `22ecd9e7`）：两轮 `arm64-v8a` Release APK（`30.5 MB`）覆盖安装实测通过；验证《密教家族到神国王朝》在 `抖音小说` 与 `手机小说` 均精准检出缺失 **15 章**（`85、206、280~283、285~288、294、461~464`）、第 284 章菜单精准浮出 `下一章将跳过第 285~288 章`、点击「一键补全」10 秒内实网补齐至 **563 章** 且抽屉顶部副标题原地实时从 `共 548 章` 刷新为 `共 563 章`、补全章均亮出「补」角标、实眼验证补全的第 285 章《引蛇出洞》（13 页）正序完整与原主源第 226 章《白骨之谷》（12 页）严格正序毫发未损、手动刷新详情页后 `563 章` 完好保活且 `adb logcat` 全程零崩溃零异常。
