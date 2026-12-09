import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../../core/api/enums.dart';
import '../../../core/api/session_page_detection.dart';
import '../../../core/api/urls.dart' as urls;
import '../../../core/auth/sso_fallback_page_parser.dart';
import 'identity_auth_web_surface.dart';

class WindowsIdentityAuthWebSurfaceController
    implements IdentityAuthWebSurfaceController {
  WindowsIdentityAuthWebSurfaceController(
    this._callbacks, {
    this.initializeEnvironment =
        _WindowsIdentityAuthWebEnvironment.ensureInitialized,
    this.createController = WebviewController.new,
  });

  final IdentityAuthWebCallbacks _callbacks;
  final Future<IdentityAuthWebAvailability> Function() initializeEnvironment;
  final WebviewController Function() createController;
  final List<StreamSubscription<dynamic>> _subscriptions =
      <StreamSubscription<dynamic>>[];

  WebviewController? _controller;
  String _currentUrl = '';
  Timer? _readyProbe;
  int _readyProbeGeneration = 0;
  (String, num, String, bool)? _lastReadyDocument;

  static const _readyProbeDelays = [
    Duration.zero,
    Duration(milliseconds: 50),
    Duration(milliseconds: 150),
  ];

  static const _learnDocumentReadyMessage = 'learny.identityAuth.learnReady';

  static final _learnHomePaths = jsonEncode([
    for (final role in CourseType.values)
      Uri.parse(urls.learnHomepage(role)).path.replaceFirst(RegExp(r'/$'), ''),
  ]);

  static final _learnDocumentReadyScript =
      '''
    (() => {
      if (window !== window.top || location.origin !== '${urls.learnPrefix}') return;
      const notify = () => window.chrome.webview.postMessage('$_learnDocumentReadyMessage');
      window.addEventListener('DOMContentLoaded', notify, {once: true});
      window.addEventListener('load', notify, {once: true});
      const courseFrameLoaded = event => {
        if (!(event.target instanceof HTMLIFrameElement)) return;
        try {
          const frame = event.target.contentWindow.location;
          const path = frame.pathname.endsWith('/') ? frame.pathname.slice(0, -1) : frame.pathname;
          if (frame.origin !== '${urls.learnPrefix}' || !$_learnHomePaths.includes(path)) return;
          document.removeEventListener('load', courseFrameLoaded, true);
          notify();
        } catch (_) {}
      };
      document.addEventListener('load', courseFrameLoaded, true);
    })()
    ''';

  static String get _readyDocumentScript =>
      '''
    (() => {
      const url = document.location;
      if (url.protocol !== 'https:' && url.protocol !== 'http:') return null;
      const timedOut = new URLSearchParams(url.search).has('login_timeout');
      const address = url.origin + url.pathname + (timedOut ? '?login_timeout=1' : '');
      const observation = [address, performance.timeOrigin, document.readyState, false, false, false, false];
      if (url.origin !== '${urls.learnPrefix}' || document.readyState === 'loading') return observation;
      const normalize = path => path.endsWith('/') ? path.slice(0, -1) : path;
      const isCourseHome = target => target.origin === url.origin &&
        $_learnHomePaths.includes(normalize(target.pathname));
      observation[3] = [...document.querySelectorAll('iframe')].some(frame => {
        try { return isCourseHome(frame.contentWindow.location); } catch (_) { return false; }
      });
      observation[6] = document.querySelector('form input[type="password"]') !== null;
      for (const link of document.links) {
        if (link.origin !== url.origin) continue;
        observation[4] ||= link.pathname === '${Uri.parse(urls.learnLogout()).path}';
        observation[5] ||= isCourseHome(link);
        if (observation[4] && observation[5]) break;
      }
      return observation;
    })()
    ''';

  @override
  Future<IdentityAuthWebAvailability> initialize() async {
    final availability = await initializeEnvironment();
    if (!availability.isAvailable) {
      return availability;
    }

    final controller = createController();
    try {
      await controller.initialize();
      await controller.setPopupWindowPolicy(
        WebviewPopupWindowPolicy.sameWindow,
      );
      await controller.setBackgroundColor(Colors.white);
    } catch (_) {
      try {
        await controller.dispose();
      } catch (_) {}
      return const IdentityAuthWebAvailability.unavailable('无法启动身份认证窗口');
    }
    _controller = controller;
    try {
      final scriptId = await controller.addScriptToExecuteOnDocumentCreated(
        _learnDocumentReadyScript,
      );
      if (scriptId == null) _report('domObserverUnavailable');
    } catch (_) {
      _report('domObserverUnavailable');
    }

    _subscriptions.add(
      controller.url.listen((url) {
        _currentUrl = url;
        _report('sourceChanged', url: url);
        // WebView2 reports source changes after the navigation starts.
        if (_callbacks.onNavigationRequest(url, canPreventNavigation: false)) {
          _cancelReadyProbe();
          unawaited(_stopNavigationSilently());
          return;
        }
        // Same-document transitions may only emit a source change.
        _scheduleReadyProbe();
      }),
    );
    _subscriptions.add(
      controller.loadingState.listen((state) {
        switch (state) {
          case LoadingState.loading:
            _report('contentLoading', url: _currentUrl);
            _callbacks.onPageStarted(_currentUrl);
            return;
          case LoadingState.navigationCompleted:
            _report('navigationCompleted', url: _currentUrl);
            // SourceChanged and completion arrive on different Dart streams.
            _scheduleReadyProbe();
            return;
          case LoadingState.none:
            return;
        }
      }),
    );
    _subscriptions.add(
      controller.webMessage.listen(
        (message) {
          if (message == _learnDocumentReadyMessage) {
            _report('domReadySignal', url: _currentUrl);
            _scheduleReadyProbe();
            return;
          }
          _callbacks.onJavaScriptMessage(message);
        },
        onError: (_, _) {
          debugPrint('[LearnY] Windows auth web message could not be decoded');
        },
      ),
    );
    return const IdentityAuthWebAvailability.available();
  }

  void _cancelReadyProbe() {
    _readyProbeGeneration++;
    _readyProbe?.cancel();
    _readyProbe = null;
  }

  void _scheduleReadyProbe([int attempt = 0]) {
    _cancelReadyProbe();
    final generation = _readyProbeGeneration;
    _readyProbe = Timer(_readyProbeDelays[attempt], () {
      unawaited(_notifyReadyDocument(generation, attempt));
    });
  }

  Future<void> _notifyReadyDocument(int generation, int attempt) async {
    final controller = _controller;
    if (controller == null) return;
    Object? document;
    try {
      document = await controller.executeScript(_readyDocumentScript);
    } catch (_) {
      // Script execution may be interrupted while the document changes.
      _report('probeInterrupted', url: _currentUrl);
    }
    if (_readyProbeGeneration != generation) return;
    if (document case [
      final String url,
      final num documentStart,
      final String readyState,
      final bool hasCourseFrame,
      final bool hasLogoutLink,
      final bool hasCourseHomeLink,
      final bool hasPasswordForm,
    ]) {
      _report(
        'documentObserved',
        url: url,
        readyState: readyState,
        hasCourseFrame: hasCourseFrame,
        hasLogoutLink: hasLogoutLink,
        hasCourseHomeLink: hasCourseHomeLink,
        hasPasswordForm: hasPasswordForm,
      );
      final uri = Uri.parse(url);
      final isLearn = isLearnAssetUri(uri);
      final ready =
          readyState == 'complete' || (isLearn && readyState == 'interactive');
      // The browser can briefly expose the previous complete document after
      // SourceChanged. A later probe can see the new page without another event.
      if ((!ready || !_matchesReportedSource(url)) &&
          attempt + 1 < _readyProbeDelays.length) {
        _scheduleReadyProbe(attempt + 1);
      }
      if (!ready) return;
      final courseHome = isLearnFallbackPageUri(uri);
      final hasLearnShell =
          isLearn &&
          !courseHome &&
          !isLearnLoginUri(uri) &&
          !isIdentityLoginUri(uri) &&
          !urls.isLearnRoamingEndpoint(uri) &&
          !hasPasswordForm &&
          (hasCourseFrame || hasCourseHomeLink);
      final readyDocument = (
        url,
        documentStart,
        courseHome ? readyState : '',
        hasLearnShell,
      );
      if (_lastReadyDocument == readyDocument) return;
      _lastReadyDocument = readyDocument;
      final observedGeneration = _readyProbeGeneration;
      await _callbacks.onPageFinished(url);
      if (hasLearnShell && observedGeneration == _readyProbeGeneration) {
        await _callbacks.onLearnShellReady?.call(url);
      }
    } else {
      _report('probeNoDocument', url: _currentUrl);
      if (attempt + 1 < _readyProbeDelays.length) {
        _scheduleReadyProbe(attempt + 1);
      }
    }
  }

  void _report(
    String stage, {
    String? url,
    String? readyState,
    bool? hasCourseFrame,
    bool? hasLogoutLink,
    bool? hasCourseHomeLink,
    bool? hasPasswordForm,
  }) => reportIdentityAuthNavigation(
    _callbacks.onNavigationDiagnostic,
    stage,
    url,
    readyState: readyState,
    hasCourseFrame: hasCourseFrame,
    hasLogoutLink: hasLogoutLink,
    hasCourseHomeLink: hasCourseHomeLink,
    hasPasswordForm: hasPasswordForm,
  );

  bool _matchesReportedSource(String readyUrl) {
    final source = Uri.tryParse(_currentUrl);
    if (source == null || source.host.isEmpty) return true;
    final ready = Uri.parse(readyUrl);
    return (source.scheme, source.host, source.port, source.path) ==
        (ready.scheme, ready.host, ready.port, ready.path);
  }

  @override
  Future<void> clearBrowsingData() async {
    final controller = _controller;
    if (controller == null) {
      return;
    }

    try {
      await controller.clearCookies();
    } catch (_) {}
    try {
      await controller.clearCache();
    } catch (_) {}
  }

  @override
  Future<void> loadUrl(String url) async {
    _cancelReadyProbe();
    _currentUrl = url;
    await _controller?.loadUrl(url);
  }

  @override
  Future<void> runJavaScript(String script) async {
    await _controller?.executeScript(script);
  }

  @override
  Future<Object?> runJavaScriptReturningResult(String script) async {
    return _controller?.executeScript(script);
  }

  @override
  Future<String?> getCookieHeaderForUrl(String url) async {
    final controller = _controller;
    final currentUrl = url.trim();
    if (controller == null || currentUrl.isEmpty) {
      return null;
    }
    final header = await controller.getCookieHeader(currentUrl);
    final normalized = header?.trim() ?? '';
    if (normalized.isEmpty) {
      return null;
    }
    return normalized;
  }

  @override
  Widget buildView() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    return DecoratedBox(
      decoration: const BoxDecoration(color: Colors.white),
      child: Webview(controller, permissionRequested: _onPermissionRequested),
    );
  }

  @override
  Future<void> dispose() async {
    _cancelReadyProbe();
    final controller = _controller;
    _controller = null;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    if (controller != null) {
      await controller.dispose();
    }
  }

  Future<void> _stopNavigationSilently() async {
    try {
      await _controller?.stop();
    } catch (_) {}
  }

  Future<WebviewPermissionDecision> _onPermissionRequested(
    String url,
    WebviewPermissionKind permissionKind,
    bool isUserInitiated,
  ) async {
    return WebviewPermissionDecision.deny;
  }
}

class _WindowsIdentityAuthWebEnvironment {
  static Future<IdentityAuthWebAvailability>? _initialization;

  static Future<IdentityAuthWebAvailability> ensureInitialized() async {
    final initialization = _initialization ??= _initialize();
    final availability = await initialization;
    if (!availability.isAvailable) {
      _initialization = null;
    }
    return availability;
  }

  static Future<IdentityAuthWebAvailability> _initialize() async {
    if (!Platform.isWindows) {
      return const IdentityAuthWebAvailability.unavailable('当前平台不支持桌面认证视图');
    }

    final version = await WebviewController.getWebViewVersion();
    if (version == null || version.trim().isEmpty) {
      return const IdentityAuthWebAvailability.missingRuntime(
        '此设备缺少 Microsoft Edge WebView2 Runtime，无法显示统一身份认证页面。',
      );
    }

    final supportDirectory = await getApplicationSupportDirectory();
    final userDataDirectory = Directory(
      path.join(supportDirectory.path, 'windows_auth_webview'),
    );
    await userDataDirectory.create(recursive: true);

    try {
      await WebviewController.initializeEnvironment(
        userDataPath: userDataDirectory.path,
      );
    } on PlatformException catch (error) {
      if (error.code == 'environment_already_initialized') {
        return const IdentityAuthWebAvailability.available();
      }
      return IdentityAuthWebAvailability.unavailable(
        error.message ?? 'Windows 认证环境初始化失败',
      );
    } catch (error) {
      return IdentityAuthWebAvailability.unavailable(
        'Windows 认证环境初始化失败：$error',
      );
    }

    return const IdentityAuthWebAvailability.available();
  }
}
