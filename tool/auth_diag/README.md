# LearnY Auth Diagnostics

Local diagnostics for the login, ticket bootstrap, fallback bootstrap, and
auto-relogin recovery chain.

## 脱敏观察学堂网页登录

在仓库根目录运行以下命令。使用本机 Edge 和本目录已经安装的 `playwright-core`。

```powershell
node tool/auth_diag/observe_login_flow.mjs
```

新建的 Edge 私密窗口会打开网络学堂。请在该窗口完成学校登录和验证，随后关闭观察窗口中的各个页面，或在终端按 Ctrl+C。

标准输出是逐行 JSON。`request` 记录请求序号、运行内页面编号、重定向来源、导航或异步调用、固定端点类别和 HTTP 方法。`response` 和 `transport-failure` 用相同的序号表示 HTTP 响应或传输失败。`window` 记录弹窗与打开它的页面。弹窗首个请求可能早于页面框架创建，此时页面编号为 `null`。`learn.other`、`identity.other` 和 `external` 使用固定类别隐藏未知路径与主机。HTTP 200 只表示收到响应，登录结果请以浏览器页面为准。

登录后可在同一窗口检查学期、作业列表和详情、课程文件列表以及教务跳转。普通脚本、图片和样式被过滤，已知的教务日历 JSONP 和文件下载请求可出现在记录中。私密窗口会拒绝保存下载，文件内容不在观测范围内。

脚本仅监听浏览器的网络事件。未审查的 URL、查询值、表单数据、请求头、响应正文、Cookie 和页面内容均不输出；脚本也不生成 HAR、截图、浏览器跟踪和会话文件。私密上下文从空白状态启动，结束时关闭。

`capture_login_context.mjs`、`run_auth_diag.ps1` 等旧探针会采集或重放票据、Cookie 和页面快照。分享本次观察结果时仅使用上述观察器的 JSON，不分享旧探针的 `.out` 或 `.profile`。

离线运行脱敏回归测试：

```powershell
node --test tool/auth_diag/observe_login_flow.test.mjs
```

## 本地验证 LearnY 生产接口

在 Windows 上，从仓库根目录打开 PowerShell 并启动验证。在标题为「LearnY 临时接口验证」的 Windows 凭据窗口输入学校账号和密码。

```powershell
$env:LEARNY_LIVE_CHECK = '1'
try { flutter test --no-pub --reporter expanded tool/auth_diag/live_school_check.dart }
finally { Remove-Item Env:LEARNY_LIVE_CHECK }
```

验证进程从空白会话开始，通过正式客户端的当前学期接口确认登录，随后读取当前课程、样本课程的文件和作业列表，以及上海时间当前周和 2027-01-04 至 17 日的两周教务日历。若教务另需校园身份认证，正式客户端按原有节流逻辑复用本次输入。`manualVerificationRequired` 或教务的 `identityVerification` 表示学校要求交互验证，可用上面的官方网页登录观察作对照。无法识别的统一身份认证响应会标记为 `manualVerificationMayBeRequired`。教务已明确要求验证或授权时，后续日期等待同一次服务授权。网页登录会话独立于验证进程。

登录输入和 Cookie 留在本次进程的内存中。Windows 凭据窗口禁用保存，关闭后清零原生输入缓冲区；工具从空白内存会话启动，验证结束时清除内存会话。终端的 JSON 仅有阶段、状态、计数和耗时，以各阶段 JSON 状态判断结果。教务结果只统计分类字段明确写为「考试」的条目。数字分类编码待核实，明确标签数为 0 时无法据此判断考试有无。

## Windows 交互验证

在仓库根目录构建独立 Debug 入口，然后启动 `LearnY School Check`。这两个命令分别构建和启动，正式应用可继续运行。

```powershell
flutter build windows --debug --no-pub --target tool/auth_diag/live_school_app.dart
powershell -NoProfile -ExecutionPolicy Bypass -File .\tool\auth_diag\run_live_school_app.ps1
```

点击「开始验证」，在学校页面完成登录和交互验证。需要核对自动重新登录登记时，可显式选择「验证自动重新登录」。临时登记使用原有产品流程和内存凭据，学校提示的信任选择由用户操作。验证使用独立 WebView2 私密控制器、临时目录、内存数据库和内存 Cookie；WebView2 启动时禁止自动保存密码和自动填充。终端实时转发临时结果文件中的阶段、状态、计数及耗时，结果页也显示同一内容。关闭窗口后启动脚本清理临时报表和 WebView2 目录。

文件和作业分别从当前课程中抽样，最多各查六门，遇到第一门有结果的课程即结束该项。`registrarTrace` 记录正式客户端的教务、WebVPN、统一身份及 OAuth 响应。路径只显示固定类别或脱敏模板，HTML 只显示已知页面类别和官方回调链接计数。遇到教务授权失败时，可点击「重新验证教务」，完成学校交互后再查询日期。当前会话在关闭窗口时清除。

`webNavigation` 记录正式 WebView 的导航阶段、学校页面类别和文档就绪状态。学堂首页的判断只记录课程框架、退出链接、课程首页链接和密码表单是否出现。

作业结果包含样本中的非空正文数。教务查询完成后会验证一份同源课程文件，最多读取 4 KiB 前缀并关闭流。文件检查仅报告 HTTP 状态、是否收到前缀和是否收到已认证文件。

## Registrar Calendar Probe

`capture_calendar_gateway.mjs` opens an isolated Edge profile for manual campus
authorization. It saves campus cookies to ignored `.out/calendar-gateway/`.
`calendar_probe_runner_test.dart` reads a snapshot of app cookies into memory,
optionally imports that capture, and calls the production calendar client.
It never changes the installed app's cookie files or prints cookie values.

For a bounded network-route comparison, set `LEARNY_PROBE_SINGLE_RANGE=1` and
run sequentially with `LEARNY_PROBE_TRANSPORT=direct` then `proxy`. The proxy mode
uses `127.0.0.1:20808`; neither mode changes system proxy settings. These probes
use only the cookie snapshot, never supply a stored password, and log only
status codes, query-free destinations and identity-page structure. A trusted
device `checkSingle` form is not evidence of a CAPTCHA or a changed password.

```powershell
conda activate aider
node tool/auth_diag/capture_calendar_gateway.mjs
$env:LEARNY_PROBE_COOKIES = "$env:APPDATA/LearnY/LearnY/cookies"
$env:LEARNY_PROBE_GATEWAY_COOKIES = "$PWD/tool/auth_diag/.out/calendar-gateway/cookies.json"
$env:LEARNY_PROBE_EXTENDED = '1'
flutter test --no-pub tool/auth_diag/calendar_probe_runner_test.dart
Remove-Item Env:LEARNY_PROBE_COOKIES, Env:LEARNY_PROBE_GATEWAY_COOKIES, Env:LEARNY_PROBE_EXTENDED
```

The extended probe independently checks a historical week, the graduate
calendar variant, the autumn Learn roster, and the actual schedule repository
using a fresh in-memory database. It reports counts and classified failures;
an empty response is not proof that a term is unpublished or fully authorized.
Inspect reported statuses: the diagnostic runner can finish successfully even
when a school service reports an error. Browser profiles and captures contain
credentials and must remain untracked.

## Why this exists

The 2026-09-12 protocol findings and coverage boundaries are maintained in
[SCHOOL_INTERFACES.md](../../docs/SCHOOL_INTERFACES.md). Additional runner flags:

| Environment variable | Meaning |
| --- | --- |
| `LEARNY_PROBE_FULL_TERM=1` | Query the verified 2026 autumn range once |
| `LEARNY_PROBE_ROSTER_ONLY=1` | Read only the current semester roster and per-course metadata; report counts and elapsed time without calendar or content reads |
| `LEARNY_PROBE_READ_CONTRACTS=1` | Sample semester/roster, notification, homework/feedback and file read contracts |
| `LEARNY_PROBE_DENSE_SAMPLE=1` | Sample a prior spring course ranked by content counts |
| `LEARNY_PROBE_PAGINATION=1` | Add size-one file and notification requests to verify pagination semantics |
| `LEARNY_PROBE_PASSWORD_LIMIT=0` | Disable identity password submissions; use for cookie-only follow-ups |
| `LEARNY_PROBE_SKIP_CREDENTIAL_LOGIN=1` | Skip the initial explicit credential-login stage |
| `LEARNY_PROBE_IDENTITY_URL` | Optional previously observed identity form to inspect |
| `LEARNY_PROBE_CREDENTIAL_JSON` | Optional in-process credential, never print or persist this value |
| `LEARNY_PROBE_USERNAME` / `LEARNY_PROBE_PASSWORD` | Explicit process-only password probe without trusted-device state; used only if credential JSON is absent, may require the school's second factor |
| `LEARNY_PROBE_SNAPSHOT_OUTPUT` | Export resulting cookies to a separate ignored snapshot, never the original source |

The read probe uses production parsers, logs shapes/counts rather than bodies,
and consumes at most a 4096-byte download prefix. Some school downloads ignore
Range; the probe stops reading the stream after the prefix. It never calls
homework submission, favorites, mark-read, or other mutation endpoints. The
runner returning a passing test does not imply every reported service succeeded:
inspect its classified report. Keep all cookie exports and browser profiles ignored.

- Keep auth debugging out of production UI flows.
- Reuse the real `Learn2018Helper` and auth core instead of writing a second
  login implementation.
- Let the operator type credentials locally without exposing them in chat.
- Produce detailed masked logs with no automatic retries or concurrency.

## Files

- `capture_login_context.mjs`
  Opens a real browser, captures the real login request body, ticket,
  browser cookies, and authenticated learn page snapshot.
- `auth_diagnostics.dart`
  Replays the captured data through production auth primitives.
- `run_auth_diag.ps1`
  Wrapper that prompts for secrets locally and stores outputs under `.out/`.

## Default flow

1. Run:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\tool\auth_diag\run_auth_diag.ps1
   ```

2. A real browser opens. Finish the login in that browser.
   Default mode is manual: type the password directly in the browser.
3. The wrapper saves:
   - `capture.json`
   - `auth-diagnostics.log`
   - `summary.json`

## Stages

- `captured_ticket_bootstrap`
  Replays a roaming ticket only when it was explicitly preserved before the
  browser consumed it.
- `captured_fallback_bootstrap`
  Replays the production-like fallback path that only has `document.cookie`
  plus the learn page HTML snapshot.
- `captured_full_cookie_session`
  Imports the full browser cookie jar and checks whether that session is
  immediately usable from Dart.
- `silent_sso_cookie_recovery`
  Removes the learn-domain session cookie and tests whether remaining cookies
  can silently recover the learn session.
- `fresh_credential_chain`
  Reuses the captured fingerprint fields and fresh credentials to run the real
  login chain end-to-end.

## Legacy Capture Handling

- Headed browser only by default.
- Manual browser password entry by default.
- No background polling against learn servers.
- No automatic retries.
- Fresh credential submission is at most one extra sequential attempt.
- The legacy browser profile and `capture.json` store live session data,
  including cookies, tickets, and full URLs. Keep them private and local.

## Optional modes

- `-Prefill`
  Re-enable script-side prefill for the browser capture. Not recommended while
  debugging credential handling.
- `-PreserveTicket`
  Abort the roaming request after capturing the ticket so
  `captured_ticket_bootstrap` can replay an unconsumed ticket.
- `-SkipFreshCredentialChain`
  Avoid the extra sequential credential-based login attempt.

## Re-run without a new browser session

If you already have a previous `capture.json`, you can reuse it:

```powershell
powershell -ExecutionPolicy Bypass -File .\tool\auth_diag\run_auth_diag.ps1 `
  -ExistingCapture .\tool\auth_diag\.out\20260327-123456\capture.json
```

## Skip the fresh credential chain

This avoids the extra credential submission and only verifies the captured
browser-based flows:

```powershell
powershell -ExecutionPolicy Bypass -File .\tool\auth_diag\run_auth_diag.ps1 `
  -SkipFreshCredentialChain
```

## Preserve ticket for Stage 1

```powershell
powershell -ExecutionPolicy Bypass -File .\tool\auth_diag\run_auth_diag.ps1 `
  -PreserveTicket -SkipFreshCredentialChain
```
