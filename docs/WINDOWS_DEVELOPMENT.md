# Windows 开发与验收

## 环境

使用 Flutter 3.41.x、Dart 3.11.x、Git，以及带“使用 C++ 的桌面开发”的 Visual Studio Build Tools 和 Windows SDK。真实 SSO 还需要 WebView2 Runtime。先运行 `flutter doctor -v` 和 `flutter pub get`。

Windows 原生开发不需要 Android 模拟器。`flutter run -d windows` 支持热重载；安卓也可以通过 USB 或无线调试真机热重载。修改共用业务逻辑会同时影响两端，仍需分别构建和验收插件、权限及输入行为。

## 启动与构建

在项目目录的 PowerShell 中：

```powershell
# 隔离示例，支持热重载
.\tool\windows_dev.ps1 -Demo

# 正式入口，使用本机真实账户与缓存
.\tool\windows_dev.ps1

# 示例断网或延迟
.\tool\windows_dev.ps1 -Demo -Network offline
.\tool\windows_dev.ps1 -Demo -Network slow -PreviousSemester

# 构建，不启动窗口
.\tool\windows_dev.ps1 -Action build -Demo
.\tool\windows_dev.ps1 -Action build -Configuration release
```

示例 debug 可执行文件在 `build/windows/x64/runner/Debug/learn_y.exe`；正式 release 在 `build/windows/x64/runner/Release/learn_y.exe`。必须保留同目录 DLL 和 `data/`，不能只复制 EXE。入口和编译参数会覆盖同一构建配置的上一次输出。

同一 Windows 登录会话只运行一个 LearnY 实例，正式版和示例版共用此规则。重复启动会唤回已有窗口，包括从最小化恢复。Windows 保留当前前台焦点时，LearnY 会在任务栏闪烁提示。实例检查发生在 Flutter 和插件初始化之前。

脚本只在当前命令进程内整理 PATH 和 PATHEXT，确保 MSBuild 内部能找到 `where.exe`、Git 和 Flutter，执行结束恢复原环境。它不修改系统环境变量。本机曾因继承的异常 PATH 导致嵌套 Flutter 报 `Unable to find git in your PATH`。

## 自动检查

```powershell
conda activate aider
.\tool\windows_dev.ps1 -Action test
flutter analyze --no-pub lib test
```

本机测试必须优先加载 aider 的 `Library/bin/sqlite3.dll`。若出现 `sqlite3_initialize` 符号缺失，应检查 DLL 搜索顺序，避免加载 LibreOffice 自带的同名库。构建日志可能提示 `Nuget is not installed`；本机后续自动下载步骤成功，最终以构建退出码和产物为准。

## 人工验收重点

- 在正常、窄窗口和最大化状态查看首页、作业、课程及学期弹窗，检查文字、滚动和遮挡。
- 首页保持每日课程，检查前后日、日期跳转和回到今天。在 9 月 13 日向后翻页应停住并询问，取消留在当天，确认才切换首页到秋季学期及 9 月 14 日。
- 周弹层在 9 月 7 日所在周向后翻页应停住并询问。取消留在原周，确认进入 9 月 14 日所在周；关闭弹层后首页学期、日期和课程列表保持不变。滑动、鼠标按钮及方向键都要检查。
- 周弹层学期选择器可独立切换，选秋季定位首周，选当前夏季定位本周。初次打开默认本周；日期选择器限制在所选学期内，未知起止日期的选项显示“待确认”。
- 用空周、稀疏周、每天六节课和一周 35 节课检查布局。空周末自动隐藏，可从显示选项恢复。每日课程全部显示，已匹配课程可直接进入详情。
- 检查简体中文字体、设置行的悬停边距、浅深外观切换；鼠标选择后不应留下焦点填色，Tab/Enter/Esc 操作仍可继续。两端内置霞鹜文楷 GB 屏幕阅读版，不依赖用户机器安装字体。开源许可可从设置查看。
- 检查周弹层外的空白、关闭按钮和 Esc 均可退出，退出后首页日期保持不变。排课推算色块应显示开始时间和锯齿底边；待安排课程提醒可以打开原文并进入课程。
- 正常校园登录后直接查看课表，不应出现钥匙、校园授权或“验证并返回”。统一身份 Cookie 应自动进入 API；需要续期时复用已启用的自动登录凭据，且教务失败不使正常的网络学堂身份失效。学校要求人工验证时应如实处理，不能视为没有课。真实 Cookie 传递及校外服务续期仍需设备验收。
- 宽布局学期入口、同步状态与刷新在侧栏，窄布局在顶部。检查作业与通知在正常课表下的可见性，以及空作业时的提醒设置入口。
- 教务刷新失败时保留可用课表；有排课推算时显示其来源提示。无任何数据的请求失败不应显示“今天没有课”。新增或退选课程后刷新，应立即更新推算安排。
- 切到上一学期、当前学期，再快速往返；列表与搜索结果必须属于选中学期。正式入口重启后应保留选择。
- 刷新、模拟断网、恢复网络后重试，检查本地内容可浏览，加载能结束，错误可查看。
- 点击通知或文件主体应打开内容；桌面左侧信封按钮应只改变读状态，手机通过左滑操作。作业右键及“更多”应打开操作菜单。
- 课程编辑中用鼠标按住卡片后直接拖动，检查 16 门课跨行、首尾排序、抓住不同位置时的落点，以及靠边停住自动滚动和松手停止。触屏仍可直接滚动，长按再拖动；右键和省略号打开紧凑菜单。完成保存后重进课程页检查顺序。
- 验证真实登录、文件打开、正文和附件提交；这些需要人工连接学校服务，示例环境不能替代。

真实 Windows 窗口、鼠标、键盘与视觉验收由项目负责人完成。自动检查不声称完成这些人工项目。

已收到的人工结果：Windows 自动重新登录成功，恢复方式为 SSO 漫游。新的课表导航等待下一轮人工反馈。

课表和首页的离线截图检查见 `tool/ui_preview/README.md`，不连接真实账户、不启动桌面窗口。它补充布局检查，不替代真实学校数据和鼠标手感验收。

2026-09-07 UI 整合检查：应用自有 `lib test tool` 静态分析通过；作业分组与提交、搜索竞态与恢复、学期边界、已读输入、提醒设置、课程拖动和学期同步的 41 项针对性检查通过。应用预览覆盖手机、平板和桌面主要页面，以及手机大字号、深色首页和提交编辑页。Windows release 与 Android debug 均构建成功，尚未发布。

本机 Android 调试包可用 `GRADLE_USER_HOME` 指向项目 `.gradle-user` 缓存后执行 `flutter build apk --debug --no-pub`，产物为 `build/app/outputs/flutter-apk/app-debug.apk`。真机安装可直接打开 APK；需要热重载时启用 USB 或无线调试，连接设备后用 `flutter run -d <设备ID>`，无需先启动模拟器。

## 安装包与课程图形版本

完成 Windows Release 构建后，可用 `.\tool\windows_release\build_windows_setup.ps1 -SkipBuild` 生成安装包。脚本支持通过 `-IsccPath`、`INNO_SETUP_ISCC` 或 Inno Setup 的系统/用户默认安装位置找到编译器，并在编译失败时停止，避免把旧文件当作新产物。

0.1.4+10（2026-09-09）包含 100 个课程矢量图形、课程玻璃样式与图标选择器。两端 Release 已构建，Windows 安装包位于 `dist/windows/LearnY-Setup-0.1.4-build10.exe`，完整运行目录位于 `dist/windows/LearnY-0.1.4-build10/`，通用 Android 包位于 `dist/android/LearnY-0.1.4+10.apk`。文件清单与 SHA-256 见 `dist/LearnY-0.1.4-build10-manifest.json`。

此轮检查覆盖旧图标编号兼容、选择/取消/保存/恢复、账号学期隔离、鼠标与触屏排序、手机键盘选择器，以及真实 Flutter 明暗与两端页面渲染；使用方式和维护入口见 [COURSE_ICONS.md](COURSE_ICONS.md)。

0.1.4+20（2026-09-12）修复网络学堂 HTTP 200 失效页漏触发自动重连，以及同步/课程目录总期限截断正在进行的恢复。Windows 免安装入口为 `dist/windows/LearnY-0.1.4-build20/learn_y.exe`，便携包为 `dist/windows/LearnY-0.1.4-build20-portable.zip`，Android 为 `dist/android/LearnY-0.1.4+20.apk`。学校未登录响应已直接核对；恢复、同步的针对性回归、改动范围静态分析和两端 Release 构建通过，未使用真实账号执行校外复登验收。
