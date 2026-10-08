# 本地构建产物保留

用户于 2026-10-08 确认：安装包只保留最新 2–3 个，构建历史最多 2 份。本项目采用 3 个分发版本、2 份完整构建副本作为上限。

## 产物与依赖的边界

- `dist/releases/v<version>-build<code>/` 是统一分发目录。按 Android build code／已验证构建顺序保留最新 3 个完整版本，各含 APK、Windows ZIP、SHA256SUMS。不能只按版本名称排序：曾存在较早的 `0.1.6 build 38/39`，随后发布的 `0.1.5 build 42` 更新。
- 只有最新 2 个版本保留 `LearnY-Windows-x64/` 解压副本，更早的保留版本仍有完整 ZIP。不要另在 `dist/android`、`dist/windows`、`build/deliverables`、`build/releases` 长期存放历史包。
- 用户运行的 `build/windows/x64/runner/Release` 和当前 Android `build/app/outputs/flutter-apk/app-release.apk` 始终保护；它们是当前工作输出，不是额外版本。运行中的旧副本不得清理。
- `.dart_tool/flutter_build/<id>` 是编译记录。检查实际 `outputs.json`／产物修改时间与目标，保留最近使用的 Windows、Android 两个目标；目录时间可能停留在首次创建日。不要删除 `.dart_tool` 整体或正在使用的记录。
- Gradle 转换缓存属于可重新生成的编译产物，确需腾出空间时在编译器停止后单独清理。`caches/modules-2` 的离线依赖、`wrapper/dists` 的工具链及项目之外的 Flutter／Android SDK／Pub 缓存默认保留。依赖的不同哈希不是构建历史，不能按「保留 2 个」随意裁减。
- 校历原文、诊断日志、必要截图、源码、Git 历史、用户资料和浏览器登录环境不作为安装包清理。低占用的调查证据无需为了数量限制而删除。

## 每次打包后的收尾

1. 先完成新包构建、嵌入版本检查和校验值验证；旧包不能在新包完成前删掉。
2. 列出要保留的 3 个分发版本和 2 份完整副本，验证 APK／ZIP 与校验清单。
3. 逐个处理超出上限的已确认目标。使用原生 PowerShell `-LiteralPath`，每次解析并核实绝对路径严格位于项目指定产物目录内；目标及全部父目录、子树有连接点／符号链接时停止。
4. 不从一个 shell 枚举路径后交给另一个 shell 删除，不使用磁盘根路径、通配符批量删除、递归项目根清理或不明来源路径。删除受到限制时保留原因；必要时可集中到项目内的待删目录供用户处理，不绕过限制。
5. 复查保留包的校验值、当前工作输出、源码状态和磁盘占用，记录结果。无需为了缓存清理重新构建整套产物。

2026-10-08 清理后的具体清单与占用见 [清理记录](STORAGE_CLEANUP_2026-10-08.md)。
