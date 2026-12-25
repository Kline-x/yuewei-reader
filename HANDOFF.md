# HANDOFF.md — 阅微项目自包含接手手册

本文档面向新接手的工程师或 AI Agent，提供无需翻阅历史会话即可直接开展开发、测试、构建与排障的完整上下文。

---

## 1. 仓库与环境坐标

| 项目信息 | 具体配置 |
| :--- | :--- |
| **当前工作仓库** | `/Users/yang/Documents/code/vibCoding/yuewei_reader` |
| **远端 Git 地址** | `https://github.com/Kline-x/yuewei-reader`（SSH: `git@github.com:Kline-x/yuewei-reader.git`） |
| **默认主干分支** | `main` |
| **历史隔离说明** | `/Users/yang/Documents/code/vibCoding/novel_reader_flutter` 为历史独立仓库，**严禁在本项目任务中修改或写入** |
| **Flutter 版本** | `3.47.4` (`stable` channel) |
| **Dart SDK 约束** | `^3.13.3` |
| **应用版本** | `1.3.5+10` (`pubspec.yaml`) |
| **Android 标识** | `applicationId = "com.kline.yuewei"`、`namespace = "com.kline.yuewei_reader"`、`JavaVersion.VERSION_17` |
| **iOS 标识** | `CFBundleDisplayName = "阅微"`、`IPHONEOS_DEPLOYMENT_TARGET = 15.0` |

### 核心依赖栈 (`pubspec.yaml`)
- **状态管理与路由**：`flutter_riverpod ^2.6.1`、`go_router ^14.6.2`
- **本地持久化**：`drift ^2.22.1`、`drift_flutter ^0.2.3`、`sqlite3_flutter_libs ^0.5.28`、`shared_preferences ^2.3.3`、`path_provider ^2.1.5`
- **网络与规则解析**：`dio ^5.7.0`、`fast_gbk ^1.0.0`、`html ^0.15.5`、`xpath_selector ^3.0.2`、`xpath_selector_html_parser ^3.0.1`、`json_path ^0.7.6`
- **文件解析与辅助**：`archive ^3.6.1`、`xml ^6.5.0`、`crypto ^3.0.6`、`cached_network_image ^3.4.1`、`characters ^1.3.0`、`intl ^0.19.0`、`lpinyin ^2.0.3`

---

## 2. 关键目录地图

```text
lib/
├── main.dart                                  # 应用启动入口、全局主题绑定与内置书源初始化
├── app/
│   ├── providers.dart                         # Riverpod 全局 Provider 注入（DB、HTTP、Repos、TTS 等）
│   └── router.dart                            # GoRouter 路由配置与 RootShell（SublimeFloatingDock 悬浮底栏）
├── core/
│   ├── database/
│   │   ├── tables.dart                        # Books (含 groupId)、BookSources、Chapters、Bookmarks、Annotations、ShelfGroups 等 10 张 Drift 表
│   │   ├── app_database.dart                  # schemaVersion = 5（yuewei_v2_db），注册全表并委托 db_migrations.dart 迁移
│   │   ├── db_migrations.dart                 # v1~v4 -> v5 渐进式幂等迁移与索引创建、generateDbUuidV4
│   │   ├── app_database.g.dart                # 唯一允许豁免 350 行红线的 Drift 生成文件
│   │   ├── bookmark_dao.dart                  # 书签查询与写入 DAO
│   │   ├── annotation_dao.dart                # 正文划线批注查询、软删与换源重映射 DAO
│   │   ├── shelf_group_dao.dart               # 书架分组增删改排与批量归类 DAO
│   │   └── reading_stats_dao.dart             # 阅读时长会话关联查询 DAO
│   ├── network/                               # Dio 封装与 GBK/UTF-8 自适应解码
│   ├── platform/
│   │   ├── host_bridge.dart                 # com.kline.yuewei/host_bridge 双端宿主通道封装（17 调用 + 5 回调）
│   │   └── host_bridge_models.dart          # HostCapabilities / VolumeKeyEvent / MediaCommandAction / PickedBookFile
│   └── storage/                               # ChapterFileStore 正文缓存与 ChapterAssetStore 插图资产存储
├── design_system/
│   ├── tokens/                                # SoftTokens / SoftPalette（4 大意境×昼夜 8 套主题与动态净空指标）
│   ├── components/                            # AmbientBackground, SublimeFloatingDock, SoftCard, SoftBottomSheet
│   └── feedback/                              # AppFeedback Toast/撤销提示封装
└── features/
    ├── shelf/                                 # 书架仓库、换源重映射、冷启动节流追更调度器、自定义分组与多选批量栏
    ├── discover/                              # 搜索历史、流式并发搜书与聚合结果展示
    ├── book_detail/                           # 详情自愈 (BookDetailLoader)、目录导航、自定义封面与重分章/重解插图
    ├── reader/
    │   ├── domain/                            # 批注样式、简繁转换器、正文净化规则引擎与单/多书 Markdown 导出
    │   ├── engine/                            # 图文协议、插图/双页排版引擎、PageTurnMode 与纸感色板
    │   ├── fonts/                             # CustomFontCodec / CustomFontManager 轻量自定义字体管理（TTF/OTF）
    │   └── presentation/                      # ReaderPage、选词/书摘图生成与预览、插图赏图、净化规则与排版抽屉
    ├── stats/                                 # 心流阅读统计聚合引擎、/stats 洞察页与 /notes 跨书笔记中心
    ├── sources/
│   │   ├── domain/                            # BookSourceRule 与 AggregatedBookMatch 模型
│   │   ├── engine/                            # RuleEvaluator, LegadoRuleAdapter, SourceCrawlerService
│   │   ├── data/                              # builtin_sources*.dart (15 组内置源) 与 SourceRepository
│   │   └── presentation/                      # 书源分组管理、并发测速与三合一导入导出
    ├── local_import/
    │   ├── data/                              # LocalImportService, ResplitTextCorpus, LocalResplitRemapper (重分章重算偏移)
    │   ├── engine/                            # 编码探测、TXT 预览与分章、EPUB 图文提取与图片尺寸探测
    │   ├── wifi/                              # WifiTransferServer (18680 端口) 支持电子书/书源/字体传输
    │   └── presentation/                      # 本地导入、TXT 分章规则设置抽屉与 Wi-Fi 传书界面
    ├── download/                              # 离线章节批量缓存管理器
    ├── tts/                                   # TtsController、后台跨章加载器、GlobalTtsMiniCapsule 与播控面板
    ├── sync/                                  # BackupSnapshotCodec v2 (兼容 v1 与规则/墓碑 LWW)、WebDAV 手动与自动同步调度器
    ├── update/                                # UpdateReleaseResolver (API + Web 直连双路竞速)、UpdateMirrorProber、ChunkedApkDownloader (6 线程 Range)、AppUpdateCacheHelper (SHA-256 秒复用)、AppUpdateBackgroundManager & AppUpdateController、更新弹窗
    └── settings/                              # 外观主题、阅读器设置、自动追更设置卡、SettingsAppUpdateCard (Wi-Fi 自动后台更新与就绪秒装) 与关于信息

android/app/src/main/
├── AndroidManifest.xml                        # 应用名 "阅微"、前台媒体服务/通知/安装权限与 FileProvider 声明
├── res/xml/
│   ├── network_security_config.xml            # 明文 HTTP 书源与局域网传书网络策略
│   └── file_paths.xml                         # FileProvider cache/yuewei_updates/ 与 yuewei_shares/ 安全路径声明
└── kotlin/com/kline/yuewei_reader/
    ├── MainActivity.kt                        # FlutterActivity 宿主通道、三方 Picker 互斥锁、媒体回调与音量键拦截
    ├── NativeTtsAndBackupHelper.kt            # Android TextToSpeech（音频焦点监听）与 SAF 文件导入导出（支持 .json/.txt/.md）
    ├── NativeMediaHelper.kt                   # Android SAF 选图（<=25MB）、二进制文件导出与 FileProvider 系统分享
    ├── NativeAppUpdateHelper.kt               # APK SHA-256 校验、未知来源权限引导与系统安装器/外链调起
    └── TtsForegroundService.kt                # 纯原生 MediaSession + Notification.MediaStyle 前台保活服务

ios/Runner/
├── Info.plist                                 # 品牌名 "阅微"、ATS、本地网络说明与 UIBackgroundModes (audio)
├── AppDelegate.swift                          # HostBridge、PHPickerViewController 选图、UIDocumentPicker、UIActivityViewController 与 MediaPlayer/TTS
└── Runner.xcodeproj/project.pbxproj           # IPHONEOS_DEPLOYMENT_TARGET = 15.0
```

---

## 3. 核心入口与路由对照表

### 启动时序 (`lib/main.dart`)
1. 调用 `WidgetsFlutterBinding.ensureInitialized()` 与 `SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)`。
2. 并行完成 `SharedPreferences.getInstance()` 与 `HostBridge.instance.initialize()`（向原生端拉取平台信息、版本号及音量键翻页支持能力）。
3. 注入 `ProviderScope` 并挂载 `YueweiApp`；首帧回调中异步调用 `sourceRepositoryProvider.ensureBuiltinSourcesSeeded()` 幂等写入 15 组内置书源，预加载 `customFontManagerProvider.notifier.loadAllRegisteredFonts()` 恢复已导入字体，并调度可取消的冷启动应用更新检查、节流静默追更器（`ShelfAutoUpdateScheduler`）与 WebDAV 冷启动自动同步（`WebdavAutoSyncScheduler`）。

### 路由表 (`lib/app/router.dart`)
- `/shelf` — 书架主页（`RootShell` Branch 0）
- `/discover` — 聚合搜书与探索页（`RootShell` Branch 1）
- `/settings` — 主题与偏好设置页（`RootShell` Branch 2）
- `/stats` — 心流阅读洞察中心页（90 天热力图、24 小时分布与 Top 10 榜）
- `/notes` — 跨书笔记中心页（全书搜索/4 色筛选/跳回阅读器与离架拦截/多书 Markdown 导出）
- `/sources` — 书源分组、测速与导入管理页
- `/sync` — WebDAV 云同步、无感自动同步与本地快照备份页
- `/import` — 本地 TXT/EPUB 导入与 Wi-Fi 传书页
- `/book?id=<bookId>` — 书籍详情与目录页（支持 `extra: AggregatedBookMatch`）
- `/reader/:bookId?chapter=<index>&offset=<charOffset>` — 沉浸阅读器页

### 双端原生方法通道 (`com.kline.yuewei/host_bridge`)
- **Dart -> 原生 (`invokeMethod`，17 项)**：`getHostCapabilities`、`setVolumeKeyIntercept`、`keepScreenOn`、`pickLocalBookFile`、`pickFontFile`、`pickImageFile`、`ttsSpeak`、`ttsStop`、`ttsIsAvailable`、`updateMediaSession`、`clearMediaSession`、`exportTextFile`、`exportBinaryFile`、`shareBinaryFile`、`pickAndReadTextFile`、`installApk`、`openExternalUrl`
- **原生 -> Dart (`_handleNativeCall`，5 项)**：`onVolumeDown`、`onVolumeUp`、`onMediaCommand`、`onTtsDone`、`onTtsError`

---

## 4. 常用门禁、测试与真机运维命令

```bash
# 全量静态分析
flutter analyze

# 全量单元测试（43 个测试文件，199 项测试，全仓 229 个非生成 Dart 文件 <= 350 行）
flutter test

# 单独运行关键门禁测试
flutter test test/host_bridge_parity_test.dart
flutter test test/app_update_test.dart
flutter test test/app_update_acceleration_test.dart
flutter test test/app_update_background_test.dart
flutter test test/db_v5_and_sync_v2_test.dart
flutter test test/db_v5_migration_test.dart
flutter test test/source_switch_annotation_remap_test.dart
flutter test test/reading_stats_test.dart
flutter test test/annotations_and_export_test.dart
flutter test test/annotation_hit_test_and_painter_test.dart
flutter test test/shelf_groups_and_batch_test.dart
flutter test test/auto_update_scheduler_test.dart
flutter test test/m7_polish_regression_test.dart
flutter test test/m7_stats_and_reader_error_test.dart
flutter test test/m8_host_media_parity_test.dart
flutter test test/chinese_variant_and_purge_test.dart
flutter test test/epub_illustrations_and_txt_split_test.dart
flutter test test/webdav_auto_sync_test.dart
flutter test test/m8_epub_reader_render_and_variant_test.dart
flutter test test/quote_card_and_all_notes_test.dart
flutter test test/book_cover_custom_and_txt_sheet_test.dart
flutter test test/m8_app_wiring_test.dart
flutter test test/m8_polish_regression_test.dart

# 非生成文件 <= 350 行红线核验
find lib test -name '*.dart' ! -name '*.g.dart' -print0 | xargs -0 wc -l | sort -n | tail -n 15

# 构建 Android arm64 Release APK 并生成 SHA-256
flutter build apk --release --target-platform android-arm64
sha256sum build/app/outputs/flutter-apk/app-release.apk

# 真机安装、强杀冷启耗时测量与异常日志排查（需连接 ADB）
adb install -r build/app/outputs/flutter-apk/app-release.apk
adb shell am force-stop com.kline.yuewei
adb shell am start -W com.kline.yuewei/com.kline.yuewei_reader.MainActivity
adb logcat -d -s flutter AndroidRuntime

# iOS 宿主编译语法检查与无签名构建（macOS）
swiftc -parse ios/Runner/AppDelegate.swift
flutter build ios --no-codesign
```
