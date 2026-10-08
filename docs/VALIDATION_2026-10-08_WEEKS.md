# 2026-10-08 课表教学周次

本轮本地迭代为 `0.1.5+44`。已批准的显示方案：首页「第 4 周 · 周四 · 10/8」，周弹层在原日期范围前加教学周；主题色仅轻强调周次，不增加标签底色。

## 规则与职责

- 现有本科秋季教学范围为 2026-09-14 至 2027-01-17；2026-10-08 属于第 4 周。
- 周一切周，跨年连续计数；周中开学时从包含首日的自然周算第 1 周。日视图不把开学前或结束后的日期计入，整周视图接受与学期交叠的首末部分周。
- 起止日期未知、缺失或反转时显示「周次待确认」，不使用 Learn 服务启用日期代替教学日历。
- `teaching_week.dart` 统一纯日期计算，UTC 仅用于年月日相减，调用者仍负责上海日期转换。`AcademicTermDates` 提供日／周查询；排课缓存复用同一规则，日期键和周次按日期预计算，课程共用。保留原有最大推算范围与单双周规则。
- `ScheduleWeekHeading` 只负责文字层级和换行；首页／弹层日期、学期选择、跨界确认仍由原有状态层负责。复用原日期更新，不新增网络请求、计时器或全局状态。

## 自动验证

- `flutter test --no-pub test/core/semester test/core/schedule test/features/home --reporter expanded`：79 项通过。涵盖周次、单双周推算、校历和缓存、日期导航、独立学期范围、取消跨界、午夜、大字号与密集课表。
- 最后补齐缺失结束日期的处理后，定向重跑 `teaching_week_test.dart`、`schedule_week_heading_test.dart`：8 项通过。明确检查第 4／5 周、回到今天、跨年、首末部分周、未知日期，以及 320／390／1440 宽度和 2 倍字体无溢出且切周入口可点击。
- `flutter analyze --no-pub lib test tool` 无问题。第一次无路径的分析包含 `build/` 中以往实验副本，报旧接口错误；正式源码、测试及工具范围的结果为准，不修改这些历史产物。
- 使用真实 `LearnYApp`、隔离演示数据、内置文楷和图标字体，在 Windows／Android 平台配置下各运行一次首页预览，均通过。预览日期固定为 2026-10-08；正常、放大文字和深色布局一并渲染，不操作真实账户或打开应用窗口。

日志在 `output/week44-tests.log`、`week44-focused-tests.log`、`week44-source-analyze.log`、`week44-preview.log`、`week44-preview-android.log`。首页预览为 `output/week44-preview/home-windows.png` 和 `home-android.png`；属于实际 Flutter 测试帧，用户负责设备最终观感验收。

## 本地构建

构建前确认 Windows 应用已关闭。正式入口构建完成并覆盖原 `build/windows/x64/runner/Release`；Windows ProductVersion／FileVersion 均为 `0.1.5+44`，Android 为 versionCode 44／versionName 0.1.5。Android 构建复用离线缓存，签名校验通过，证书 SHA-256 延续 `a103a8442a1431d781f05e9d2ef2bf5c4ead155934fa7a343dc2e1a115833269`。

分发目录为 `dist/releases/v0.1.5-build44/`，打包校验两端嵌入版本、三份 shader 和完整 Windows 运行时；`sha256sum --check SHA256SUMS.txt` 两项均通过。

- APK SHA-256：`cd80d4022b0a467a62750e769491d6a4d7880f02479d0d4ef0ba00af254db80b`。
- Windows ZIP SHA-256：`33e56f7dfeb344bc76e8002bde2c73bc8131831059c8bedb2ec3b8ce8712932f`。

日志：`output/week44-windows-build.log`、`week44-android-build.log`、`week44-package.log`、`week44-signature.log`。本轮为本地交付，公开 Release 未变。
