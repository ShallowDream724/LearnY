# 发布构建

正式入口为 `lib/main.dart`。`tool/ui_preview/device_preview.dart` 等演示入口不用于发布。

1. 同步 `pubspec.yaml` 的版本和递增构建号、`CHANGELOG.md`、README 下载链接及 `docs/releases/<版本>.md`。运行 `flutter analyze --no-pub lib test tool`，检查自有源码、测试和工具；根目录全扫描还会包含本机 build 内的旧预览草稿和第三方示例。完成与改动相称的检查和 Flutter 界面预览；不要为重新打包重复运行无关的完整检查。
2. Windows 使用 `./tool/windows_dev.ps1 -Action build -Configuration release`，该脚本规范化本机 PATH 并保留 Git／Flutter／系统工具。Android 按下方 ARM64 命令构建。两个构建使用相同源码和版本。
3. 在 PowerShell 调用 `./tool/package_release.ps1 -Version 0.1.7 -BuildNumber 46 -Arm64Only -AaptPath <Android SDK 的 aapt.exe>`，参数替换为本次版本。脚本核对 EXE／APK 内嵌版本、Android 包名和架构、两端的 UnRAR 库及三份着色器，复制完整 Windows 目录，并生成 APK、免安装 ZIP 和 SHA256SUMS。输出在 `dist/releases/v<版本>-build<构建号>/`，已存在目录不会覆盖。
4. 只提交本次源码、文档和工具，不提交账户数据、个人环境文件或整个 output/dist。版本 tag 使用相同运行源码和版本；构建后仅发布说明、打包校验文本发生变化时，可使用后续提交，但必须记录构建源码提交，并核对 `lib/`、平台工程、资源和版本文件未变。正式发布使用独立 `v<版本>` tag，不挪动历史 Beta tag。
5. 在用户授权发布的范围内推送对应源码/tag，使用 `gh release create` 的 `--notes-file docs/releases/<版本>.md` 上传两端产物与校验值，正式版不设置 prerelease。确认 tag 目标、Latest 状态、内嵌版本和 GitHub 资产 SHA-256 与本地一致。

Windows 分发必须包含 EXE、插件 DLL、Flutter runtime 和 `data/`。Flutter 桌面应用不能只复制单个 EXE；免安装 ZIP 解压即可运行，无安装向导。

`SHA256SUMS.txt` 使用 UTF-8 无 BOM 和 LF 换行，保证 Windows、Linux 与 macOS 的校验工具都能读取。上传前在分发目录运行 `sha256sum --check SHA256SUMS.txt`；GitHub 资产的 `digest` 应与相应本地文件 SHA-256 一致，无须为验证重复下载整个安装包。

## 同版更新与版本检测

首次发布某个版本用 `v0.1.7` 形式的 tag，标题使用 `LearnY 0.1.7 (build 46)`。相同版本继续发修订时，递增 pubspec 的构建号并新建独立 tag，例如 `v0.1.7+47`，标题也同步更新。保留旧 tag，避免覆盖旧版下载。发布说明开头沿用 `2026-12-17 · build 46 · Android ARM64 / Windows x64` 格式。

从 0.1.7 build 46 起，客户端先比较语义版本，版本相同时只在两端有明确数字且远端 build 更高时提示更新。build 按 tag 的数字后缀、发布标题、说明日期行的顺序读取。网页兜底路径只读取 tag，因此同版本后续发布应保留 `+构建号`。旧版客户端只比较语义版本。启动时后台检测，在「我的 → 关于 LearnY → 检查更新」可手动重查，点击「打开」进入下载页。

## Android ARM64 手机安装包

为 ARMv8 手机单独分发 `arm64-v8a` 包时，可使用当前 Flutter SDK 的单架构拆包命令。最后一个参数让拆包沿用项目的 Android 构建号，便于同版本覆盖安装。

```sh
flutter build apk --release --no-pub --target lib/main.dart --target-platform android-arm64 --split-per-abi --android-project-arg=force-version-code-ignoring-abi=true
```

用 `aapt dump badging` 核对包名、构建号和唯一的 `native-code: 'arm64-v8a'`，再用 `apksigner verify --print-certs` 比对上一版证书。打包脚本的 `-Arm64Only` 开关读取 `app-arm64-v8a-release.apk`，输出 `LearnY-<版本>-arm64-v8a.apk` 并生成校验清单。

## Android 签名连续性

当前 `android/app/build.gradle.kts` 的 release 配置沿用既有 debug signing config。
0.1.4 与 Beta build 29 已核对为同一证书，SHA-256 指纹为
`a103a8442a1431d781f05e9d2ef2bf5c4ead155934fa7a343dc2e1a115833269`，因此可覆盖升级。
换构建机器时必须由维护者保留原签名密钥，不能生成新 debug keystore 后直接替换发布；
专用发布签名与升级迁移应作为独立工程任务处理，密钥不进入仓库。可使用 Android SDK 的
`apksigner verify --print-certs <apk>` 比较新旧安装包证书。
