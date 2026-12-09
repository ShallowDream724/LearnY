import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:learn_y/core/api/learn_api.dart';
import 'package:learn_y/core/auth/auth.dart';
import 'package:learn_y/core/database/database.dart';
import 'package:learn_y/core/design/app_font.dart';
import 'package:learn_y/core/providers/api_client_provider.dart';
import 'package:learn_y/core/providers/app_providers.dart';
import 'package:learn_y/features/auth/widgets/identity_auth_flow_screen.dart';
import 'package:learn_y/features/auth/widgets/identity_auth_web_surface.dart';
import 'package:learn_y/features/auth/widgets/identity_auth_web_surface_windows.dart';
import 'package:webview_windows/webview_windows.dart';

import 'live_school_credential_prompt.dart';
import 'live_school_file_prefix.dart';
import 'live_school_reads.dart';
import 'registrar_route_trace.dart';

File? _reportFile;

void main() {
  if (!kDebugMode || !Platform.isWindows) exit(1);
  WidgetsFlutterBinding.ensureInitialized();
  debugPrint = (_, {wrapWidth}) {};
  FlutterError.onError = (_) => _log({'stage': 'window', 'status': 'failed'});
  PlatformDispatcher.instance.onError = (_, _) {
    _log({'stage': 'runtime', 'status': 'failed'});
    return true;
  };

  final profilePath = Platform.environment['LEARNY_SCHOOL_CHECK_PROFILE'];
  final reportPath = Platform.environment['LEARNY_SCHOOL_CHECK_REPORT'];
  if (profilePath == null || reportPath == null) exit(1);
  final profile = Directory(profilePath);
  final reports = File(reportPath);
  if (profile.parent.path != reports.parent.path ||
      FileSystemEntity.typeSync(reportPath, followLinks: false) !=
          FileSystemEntityType.file) {
    exit(1);
  }
  _reportFile = reports;
  if (Platform.environment['WEBVIEW2_USER_DATA_FOLDER'] != profilePath ||
      FileSystemEntity.typeSync(profilePath, followLinks: false) !=
          FileSystemEntityType.directory ||
      profile.listSync(followLinks: false).isNotEmpty) {
    _log({'stage': 'privateWebView', 'status': 'missingEmptyProfile'});
    exit(1);
  }

  final vault = _MemoryCredentialVault();
  final helper = Learn2018Helper(
    config: HelperConfig(
      cookieJar: CookieJar(),
      campusCredentialProvider: vault.campusCredential,
    ),
  );
  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWith((ref) {
          final database = AppDatabase(NativeDatabase.memory());
          ref.onDispose(database.close);
          return database;
        }),
        secureStorageProvider.overrideWith(
          (_) => throw StateError('This build uses temporary credentials'),
        ),
        credentialVaultProvider.overrideWithValue(vault),
        apiClientProvider.overrideWithValue(helper),
        authEntryCoordinatorProvider.overrideWith((ref) {
          return AuthEntryCoordinator(
            sessionBootstrapper: ref.read(ssoSessionBootstrapperProvider),
            authReloginService: ref.read(authReloginServiceProvider),
            autoReloginCapabilityStore: ref.read(
              autoReloginCapabilityStoreProvider,
            ),
            onLoginSuccess: (_) async {},
          );
        }),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'LearnY 临时学校接口验证',
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(fontFamily: AppFont.family, useMaterial3: true),
        home: _SchoolCheckPage(
          helper: helper,
          profilePath: profilePath,
          vault: vault,
        ),
      ),
    ),
  );
}

class _SchoolCheckPage extends StatefulWidget {
  const _SchoolCheckPage({
    required this.helper,
    required this.profilePath,
    required this.vault,
  });

  final Learn2018Helper helper;
  final String profilePath;
  final _MemoryCredentialVault vault;

  @override
  State<_SchoolCheckPage> createState() => _SchoolCheckPageState();
}

class _SchoolCheckPageState extends State<_SchoolCheckPage> {
  final _results = <String>[];
  bool _started = false;
  bool _finished = false;
  bool _canRetryRegistrar = false;
  bool _closing = false;
  late final AppLifecycleListener _lifecycle;
  late final RegistrarRouteTrace _trace;
  Future<IdentityAuthWebAvailability>? _privateEnvironment;

  @override
  void initState() {
    super.initState();
    final traceClock = Stopwatch()..start();
    _trace = RegistrarRouteTrace((status, fields) {
      _report('registrarTrace', status, traceClock, fields);
    });
    widget.helper.dio.interceptors.add(_trace);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        await _clearSession();
        return AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_clearSession());
    super.dispose();
  }

  Future<void> _clearSession() async {
    if (_closing) return;
    _closing = true;
    widget.helper.dio.interceptors.remove(_trace);
    widget.helper.dio.close(force: true);
    await widget.vault.clear();
    await widget.helper.cookieJar.deleteAll();
  }

  Future<IdentityAuthWebAvailability> _initializePrivateWebView() async {
    final clock = Stopwatch()..start();
    try {
      await WebviewController.initializeEnvironment(
        userDataPath: widget.profilePath,
        inPrivate: true,
      );
      _report('privateWebView', 'ok', clock);
      return const IdentityAuthWebAvailability.available();
    } catch (_) {
      _report('privateWebView', 'unavailable', clock);
      return const IdentityAuthWebAvailability.unavailable(
        '无法启动 WebView2 私密窗口',
      );
    }
  }

  Future<void> _start({bool enroll = false}) async {
    if (_started) return;
    final clock = Stopwatch()..start();
    var request = const AuthEntryRequest.loginOnly();
    if (enroll) {
      try {
        final input = promptSchoolCredential();
        if (input == null) return;
        if (input.username.isEmpty || input.password.isEmpty) {
          _report('login', 'missingInput', clock);
          return;
        }
        request = AuthEntryRequest.loginAndEnableAutoRelogin(
          input: AutoReloginSetupInput(
            username: input.username,
            password: input.password,
          ),
        );
      } catch (_) {
        _report('credentialPrompt', 'failed', clock);
        return;
      }
    }

    setState(() => _started = true);
    try {
      final result = await _openLogin(request);
      if (result == null) {
        _report('login', 'cancelled', clock);
        return;
      }
      _report('login', 'sessionEstablished', clock);
      if (enroll) {
        _report(
          'autoReloginEnrollment',
          result.autoReloginConfigured ? 'ok' : 'unverified',
          clock,
        );
      }
      _canRetryRegistrar =
          await runSchoolReadChecks(
            widget.helper,
            clock,
            _report,
            probeFilePrefix: (files) =>
                probeCourseFilePrefix(widget.helper, files, _report),
          ) ==
          RegistrarReadOutcome.needsAuthorization;
    } catch (_) {
      _report('check', 'failed', clock);
    } finally {
      if (mounted) setState(() => _finished = true);
    }
  }

  Future<AuthEntryResult?> _openLogin(AuthEntryRequest request) {
    final clock = Stopwatch()..start();
    return Navigator.of(context).push<AuthEntryResult>(
      MaterialPageRoute(
        builder: (_) => IdentityAuthFlowScreen(
          request: request,
          onNavigationDiagnostic: (event) => _reportWebNavigation(event, clock),
          webSurfaceFactory: (callbacks) =>
              WindowsIdentityAuthWebSurfaceController(
                callbacks,
                initializeEnvironment: () =>
                    _privateEnvironment ??= _initializePrivateWebView(),
              ),
        ),
      ),
    );
  }

  void _reportWebNavigation(Map<String, Object> event, Stopwatch clock) {
    const statuses = {
      'contentLoading',
      'documentObserved',
      'domObserverUnavailable',
      'domReadySignal',
      'fallbackDocumentChanged',
      'fallbackPageRejected',
      'fallbackPageVerified',
      'fallbackStarted',
      'navigationCompleted',
      'openCourseHome',
      'openCourseHomeFailed',
      'pageFinished',
      'pageFinishedBusy',
      'probeInterrupted',
      'probeNoDocument',
      'sourceChanged',
    };
    const pages = {
      'identity',
      'learnCourseHome',
      'learnLogin',
      'learnOther',
      'learnRoleRedirect',
      'learnRoamingCallback',
      'learnRoot',
      'other',
      'unavailable',
    };
    const readyStates = {'complete', 'interactive', 'loading'};
    final status = event['stage'];
    final page = event['page'];
    final ready = event['readyState'];
    _report(
      'webNavigation',
      statuses.contains(status) ? status as String : 'unknown',
      clock,
      {
        'page': pages.contains(page) ? page : 'unknown',
        if (ready != null)
          'readyState': readyStates.contains(ready) ? ready : 'unknown',
        for (final key in [
          'hasCourseFrame',
          'hasLogoutLink',
          'hasCourseHomeLink',
          'hasPasswordForm',
        ])
          if (event[key] is bool) key: event[key],
      },
    );
  }

  Future<void> _retryRegistrar() async {
    if (!_finished || !_canRetryRegistrar) return;
    final clock = Stopwatch()..start();
    setState(() => _finished = false);
    try {
      final result = await _openLogin(const AuthEntryRequest.loginOnly());
      if (result == null) {
        _report('registrarRecheck', 'cancelled', clock);
        return;
      }
      _report('registrarRecheck', 'sessionEstablished', clock);
      _canRetryRegistrar =
          await runRegistrarReadChecks(widget.helper, _report) ==
          RegistrarReadOutcome.needsAuthorization;
    } catch (_) {
      _report('registrarRecheck', 'failed', clock);
    } finally {
      if (mounted) setState(() => _finished = true);
    }
  }

  void _report(
    String stage,
    String status,
    Stopwatch clock, [
    Map<String, Object?>? extra,
  ]) {
    if (_closing) return;
    final output = {
      'stage': stage,
      'status': status,
      'elapsedMs': clock.elapsedMilliseconds,
      ...?extra,
    };
    _log(output);
    if (mounted) setState(() => _results.add(jsonEncode(output)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('LearnY 临时学校接口验证')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (!_started) ...[
            const Text('在学校页面完成登录和验证。结果仅显示状态、计数和耗时。'),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton(onPressed: _start, child: const Text('开始验证')),
                OutlinedButton(
                  onPressed: () => _start(enroll: true),
                  child: const Text('验证自动重新登录'),
                ),
              ],
            ),
          ] else if (!_finished) ...[
            const Text('正在验证接口…'),
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ] else ...[
            const Text('验证结束，可关闭此窗口。'),
            const SizedBox(height: 12),
            if (_canRetryRegistrar) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: _retryRegistrar,
                  child: const Text('重新验证教务'),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ],
          for (final report in _results) SelectableText(report),
        ],
      ),
    );
  }
}

final class _MemoryCredentialVault implements CredentialVault {
  StoredCredential? _credential;

  @override
  Future<StoredCredential?> read() async => _credential;

  @override
  Future<bool> hasCredential() async => _credential != null;

  @override
  Future<void> save(StoredCredential credential) async =>
      _credential = credential;

  @override
  Future<void> clear() async => _credential = null;

  Future<Credential> campusCredential() async {
    final credential = _credential;
    if (credential == null) return const Credential();
    return Credential(
      username: credential.username,
      password: credential.password,
      fingerPrint: credential.fingerPrint,
      fingerGenPrint: credential.fingerGenPrint,
      fingerGenPrint3: credential.fingerGenPrint3,
      deviceName: credential.deviceName,
      singleLoginEnabled: credential.singleLoginEnabled,
    );
  }
}

void _log(Map<String, Object?> output) {
  try {
    _reportFile?.writeAsStringSync(
      '${jsonEncode(output)}\n',
      mode: FileMode.append,
      flush: true,
    );
  } on FileSystemException {
    // The window still shows completed checks if the launcher is interrupted.
  }
}
