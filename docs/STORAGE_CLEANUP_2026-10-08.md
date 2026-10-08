# 2026-10-08 本地构建产物清理

用户授权谨慎清理项目旧安装包和构建历史；只处理 `D:\learnx-flutter` 内已确认的生成产物。没有清理 D 盘根目录、其他项目、SDK、源码、Git 或用户资料，也没有启动应用窗口。

## 占用结果

| 范围 | 清理前 GiB | 清理后 GiB |
| --- | ---: | ---: |
| 整个项目 | 26.263 | 8.074 |
| `dist` 分发与副本 | 11.15 | 0.85 |
| `.gradle-user` | 7.49 | 2.31 |
| `build` | 5.48 | 3.69 |
| `.dart_tool` | 1.43 | 0.50 |

同一只读遍历口径的项目文件大小减少 **18.188 GiB**（28,199,244,651 → 8,669,901,584 bytes）。检查不跟随连接点／符号链接，数值为普通文件大小合计，不声称是 NTFS 实际分配块的精确总量。D 盘检查后剩余 **33.293 GiB**；同期可能有其他清理，不把整个磁盘空间变化全部归因于本项目。

## 删除与保留

- 逐个删除 18 个已被替代的 `dist/releases` 旧版本：0.1.4-beta 至 build 41，包括更早的 0.1.6 build 38/39。保留完整 APK／ZIP／SHA256SUMS 的 build 42、43、44。
- 清理 `dist/android` 的 14 个旧 APK、`dist/windows` 的旧构建／安装器／ZIP，以及 `build/deliverables`、`build/releases` 中更早的交付副本。已核对内容为旧 LearnY 产物，没有未知文件；旧 Windows 副本中也未发现数据库、浏览器会话或密钥文件。
- build 42 移除重复解压目录，APK／ZIP／校验清单保留；完整 Windows 副本只留 build 43、44。用户运行的原 `build/windows/x64/runner/Release` 保留。
- Flutter 编译记录由 13 个减为 2 个，按实际产物时间确认当前 Windows／Android 记录 `9eb3a7c45b002d469c76815f129b01b4`、`f65eeb44778de7ed6c9d4bd5e031d439`，没有按旧目录时间误删当前记录。
- 清理过期 Windows Debug 和 Android Debug／更早 APK 输出，保留当前两端 Release 输出。
- 编译进程已停止，Gradle 查询确认没有 daemon 运行后，单独清理 5,561,965,713 bytes 的 `caches/8.14/transforms`。离线 `modules-2`、Gradle 8.14 wrapper、SDK 及其他必要缓存保留；下次首次构建需重新生成转换缓存，可能稍慢。
- 小体积校历原文、诊断日志、截图、未提交文档／资源和 `tool/auth_diag/.profile` 登录环境继续保留。

所有删除使用单个已核实目标的原生 PowerShell `Remove-Item -LiteralPath`，先检查固定项目边界、明确白名单、完整父路径和子树的连接点、保留产物以及运行进程。未跨 shell 传递删除路径，未使用通配符递归删除；没有发生自动审批拦截或改换方式绕过限制。

## 校验与持久规则

- build 42、43、44 的 APK／Windows ZIP 在清理前后均通过各自 `SHA256SUMS.txt` 校验。
- 当前 Windows 为 `0.1.5+44`，61 个运行文件逐项与 build 44 分发副本比较 SHA-256，一致。
- 当前 Android Release SHA-256 仍为 `cd80d4022b0a467a62750e769491d6a4d7880f02479d0d4ef0ba00af254db80b`。
- 在只读调用中传入 `D:\` 和 `..\`，两种不安全路径均在参数白名单校验时拒绝，未访问或操作目标文件。
- 检查确认分发版本 3 个、完整副本 2 份、Flutter 编译记录 2 个；源码变更仅为本轮保留规则与记录，原有 `.metadata` 修改保留。
- [AGENTS.md](../AGENTS.md)、[产物保留规则](BUILD_ARTIFACT_RETENTION.md) 和 README 已记录后续打包收尾要求。没有向打包脚本加入隐式批量删除。

本机审计证据在 `output/storage-audit-2026-10-08.json`、`storage-details-2026-10-08.json`、`storage-after-2026-10-08.json`、`storage-removals-2026-10-08.jsonl`、`storage-verification-2026-10-08.json`。生成脚本为本次已审阅路径的独立操作，固定校验当前 build 44，不用于未经重新核实的未来清理。
