# LearnY

<div align="center">

清华大学网络学堂第三方客户端

[![Release](https://img.shields.io/github/v/release/ShallowDream724/LearnY?include_prereleases&display_name=tag&label=Release)](https://github.com/ShallowDream724/LearnY/releases)
[![Platform](https://img.shields.io/badge/Platform-Windows_%7C_Android-3DDC84)](https://github.com/ShallowDream724/LearnY/releases)
[![Flutter](https://img.shields.io/badge/Flutter-3.47-02569B?logo=flutter&logoColor=white)](https://flutter.dev/)
[![Stars](https://img.shields.io/github/stars/ShallowDream724/LearnY?style=flat&label=Stars)](https://github.com/ShallowDream724/LearnY/stargazers)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

[下载 0.1.7](https://github.com/ShallowDream724/LearnY/releases/tag/v0.1.7) · [最新版本](https://github.com/ShallowDream724/LearnY/releases/latest) · [更新日志](CHANGELOG.md) · [问题反馈](https://github.com/ShallowDream724/LearnY/issues)

当前正式版为 0.1.7 build 46。查看[更新内容与安装说明](docs/releases/0.1.7.md)。

如果这个项目对你有帮助，欢迎点一个 Star，这会让 LearnY 更容易被更多同学看到。

</div>

---

## LearnY 是什么

LearnY 面向清华大学网络学堂的日常使用场景，围绕课程、作业、通知和文件，提供适合 Windows、手机和平板使用的客户端体验。

它的目标不是把网页简单搬进 App，而是把真正高频的内容重新组织起来，让你更快看到今天该看的课、该交的作业、未读通知和需要处理的文件。

## 当前提供的能力

- 首页聚合今日课程、紧急 DDL、未读通知、未读文件和收藏入口
- 课表支持日 / 周视图、跨周浏览及日期跳转，按课程数量紧凑呈现，刷新失败时保留缓存
- 课程页支持课程总览、课程详情、课程内搜索，以及通知 / 作业 / 文件统一查看
- 作业页支持状态筛选、提交记录、教师评语和反馈附件查看
- 通知支持已读 / 未读管理，附件可直接进入统一文件链路
- 文件支持收藏、下载、缓存、ZIP / RAR 浏览和 PDF 续读
- 全局搜索可覆盖课程、通知、作业、文件与附件，并支持拼音和常见后缀关键词
- 支持本地缓存、离线浏览、同步刷新，以及用户显式开启的自动重新登录
- 支持学期切换，分别保存学校当前学期与用户正在浏览的学期

## 下载与平台

| 平台 | 状态 | 说明 |
| --- | --- | --- |
| Android ARM64 | 已提供正式版 | 下载 `arm64-v8a.apk` 覆盖安装 |
| Windows x64 | 已提供正式版 | 下载免安装 ZIP，完整解压后运行 `learn_y.exe`，保留同目录 DLL 与 `data/` |
| iOS | 暂未公开提供 | 仓库中保留了 iOS 工程，但目前没有 macOS / Xcode 打包与签名环境 |

目前仓库首页暂不放真实课程截图，避免把个人课程数据直接公开在宣传页里。后续如果补展示图，会使用假数据重新生成。

## 适合用来做什么

- 更快查看今天最值得关注的课程与作业
- 用更集中、更顺手的方式管理课程通知和附件
- 在移动端稳定查看缓存内容，而不是每次都回网页里找
- 把课程文件、通知附件、作业附件放进同一条访问链路里处理

## 功能亮点

### 首页

- 今日课程、紧急作业、未读通知、未读文件集中展示
- 收藏文件提供轻量入口，减少来回翻课程页

### 课程

- 课程列表支持排序、自定义图标、简称，以及 20 色自动避重和手动配色
- 课程详情把通知、作业、文件整合到同一处
- 课程内搜索直接覆盖课程相关内容，而不是只搜单一类型

### 作业

- 可查看截止时间、提交状态、提交记录和教师评语
- 支持将“无需提交”的作业降到列表底部，减少首页和作业页干扰

### 文件

- 统一处理课程文件、通知附件、作业附件、教师反馈附件
- ZIP 和单卷 RAR 可浏览目录、按需打开条目。加密、分卷或需要较大解压内存的 RAR 可用外部应用打开
- PDF 自动记住上次阅读页码。更新到新文件后从首页开始

### 搜索

- 支持课程、通知、作业、文件混合搜索
- 支持附件命中、拼音匹配、收藏 / 下载等意图词，以及常见后缀关键词

## 技术实现

| 类别 | 方案 |
| --- | --- |
| Framework | Flutter + Dart |
| State | Riverpod |
| Routing | GoRouter |
| Local Data | Drift / SQLite |
| Network | Dio + CookieJar |
| Secure Storage | flutter_secure_storage |
| File Preview | pdfrx + archive + UnRAR |

## 开发

### 环境

- Flutter 3.47.x
- Dart 3.13.x
- Android SDK

### 启动

Windows 本地运行、热重载和人工验收见 [Windows 开发文档](docs/WINDOWS_DEVELOPMENT.md)。没有课程或作业时可使用[隔离示例环境](docs/DEMO.md)。当前实现边界与后续计划见[架构文档](docs/ARCHITECTURE.md)。

Android 模拟器的本机启动参数、安装和课程页验证见 [Android 开发文档](docs/ANDROID_DEVELOPMENT.md)。

本地安装包保留最新 2 个完整版本，完整解压副本最多 2 份。每次打包后保护用户当前运行目录及离线依赖，具体范围见[产物保留规则](docs/BUILD_ARTIFACT_RETENTION.md)。

学校接口、认证链路和实测边界见[学校接口文档](docs/SCHOOL_INTERFACES.md)；开学日、考试周和后续年度的数据维护见[教学校历维护](docs/ACADEMIC_CALENDAR.md)。

```bash
flutter pub get
flutter run
```

### 校验

```bash
flutter analyze
flutter test
flutter build apk --release
```

## 路线图

- 继续打磨主题系统与课程页自定义能力
- 继续提升文件预览与阅读体验
- 逐步补齐更完整的对外展示素材
- 在具备 macOS 环境后推进 iOS 打包与分发

## 说明

- 本项目为非官方第三方客户端，与清华大学官方无隶属关系
- 请仅用于个人学习与课程管理，不要进行滥用请求或破坏性操作
- 网络学堂相关接口可能随学校端调整而变化

## License

项目自有代码采用 MIT 许可。第三方组件沿用各自许可，包括 [UnRAR](third_party/unrar/third_party/unrar/license.txt)。
