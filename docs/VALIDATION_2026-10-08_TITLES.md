# 2026-10-08 Windows 标题回归修复

本轮本地迭代为 `0.1.5+43`。用户反馈 Windows 首页问候语及作业、课程标题缩成正文大小，手机未见同样问题。

## 根因与边界

`StudyReadingInk` 为交互创建透明 `Material`，没有传递原来的默认文字样式。Flutter Material 内部使用 `widget.textStyle ?? Theme.of(context).textTheme.bodyMedium`，覆盖了 AppBar 的标题样式。回归测试在修复前实际读到 14 dp，而主题标题要求 24 dp；Windows `SemesterPageTitle` 的无显式样式分支受影响，手机显式 `headlineSmall` 分支及设置的显式样式不受此原因影响。

修复放在共享阅读层，通过框架 `DefaultTextStyle.wrap` 传递宿主完整的字体、字号、行高、换行、最大行数和截断规则。透明 Material 继续提供 Ink 交互，光学渲染及按钮样式职责不变；没有在首页、作业或课程页添加分别指定字号的补丁。子内容显式样式仍能覆盖自己的字段。

## 验证

- 修复前证据：`output/title43-repro.log`，标题预期 24、实际 14。
- `flutter test --no-pub test/core/design test/core/shell test/features/profile/appearance_menu_test.dart test/features/files/file_type_filter_navigation_test.dart`：42 项通过。
- 新增 `page_heading_test.dart`：2 项通过，使用真实 `LearnYApp`、GoRouter 和隔离演示数据，逐个检查首页、作业、课程、设置的最终 `RenderParagraph` 字号、字体和行高。Windows 视图 1440×960，四个标题均为 24 dp；Android 390×844，前三个保留 18 dp 小屏学期标题，设置保留 24 dp。
- 阅读层回归同时覆盖浅／深主题、继承样式、显式子样式、最大行数和 ellipsis；材质、导航手势、预测返回、菜单等原检查保持通过。
- `flutter analyze --no-pub lib test tool` 无问题；`git diff --check` 通过。

日志：`output/title43-tests.log`、`title43-pages.log`、`title43-analyze.log`。检查验证 Flutter 文字层级，不操作真实学校账户或用模拟截图替代用户设备验收。

## 构建与本地覆盖

用户正常关闭正在运行的 Windows 窗口后，正式入口构建完成并覆盖原 `build/windows/x64/runner/Release`。可执行文件的 ProductVersion 和 FileVersion 均为 `0.1.5+43`；Android 同步构建为 versionCode 43，签名延续 `a103a8442a1431d781f05e9d2ef2bf5c4ead155934fa7a343dc2e1a115833269`。

本地分发目录为 `dist/releases/v0.1.5-build43/`，打包核对版本、三份 shader 和完整 Windows 运行时。APK SHA-256：`25e7fc79cb372361fc90a515e0d3ceb66d3467476960d370336b02c52b12f1e6`；Windows ZIP：`ae57ff2b80359e1969aa1a5a4d44b0cfe8fcfb02bfaf14fea573ab0677877037`。本轮未替换公开 Release。

构建和打包日志：`output/title43-windows-build.log`、`title43-android-build.log`、`title43-package.log`、`title43-signature.log`。
