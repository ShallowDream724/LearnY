import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/enums.dart';
import '../../../core/api/models.dart';
import '../../../core/api/urls.dart' as urls;
import '../../../core/auth/auth.dart';
import '../../../core/auth/campus_cookie_bridge.dart';
import '../../../core/providers/api_client_provider.dart';
import '../../../core/design/app_theme_colors.dart';
import '../../../core/design/app_materials.dart';
import '../../../core/design/colors.dart';
import '../../../core/design/typography.dart';
import 'identity_auth_web_surface.dart';
import 'campus_login_continuation.dart';

class IdentityAuthFlowScreen extends ConsumerStatefulWidget {
  const IdentityAuthFlowScreen({
    super.key,
    required this.request,
    this.webSurfaceFactory = createIdentityAuthWebSurfaceController,
    this.onNavigationDiagnostic,
  });

  final AuthEntryRequest request;
  final IdentityAuthWebSurfaceController Function(IdentityAuthWebCallbacks)
  webSurfaceFactory;
  final IdentityAuthNavigationDiagnosticCallback? onNavigationDiagnostic;

  @override
  ConsumerState<IdentityAuthFlowScreen> createState() =>
      _IdentityAuthFlowScreenState();
}

class _IdentityAuthFlowScreenState
    extends ConsumerState<IdentityAuthFlowScreen> {
  static const _accountMismatchNotice =
      '统一身份页面登录的账号与 LearnY 中输入的账号不同。请在 LearnY 重新输入同一账号以启用自动重新登录。';

  late final IdentityAuthWebSurfaceController _webSurfaceController;
  late final CampusLoginContinuation _campusLogin;
  late final SsoRoamingNavigation _roamingNavigation;

  Map<String, String>? _capturedFormData;
  String? _capturedTrustedFingerGenPrint;
  String? _capturedTrustedDeviceName;
  bool _capturedSingleLoginEnabled = false;
  bool _submittedDifferentAccount = false;
  bool _didRequestTrustedBrowserEnrollment = false;
  bool _isTrustedBrowserRefreshPass = false;
  String? _bootstrappedUsername;
  bool _canRetryEnrollment = false;
  AuthEntryResult? _pendingEnrollmentResult;
  Completer<void>? _trustedBrowserCaptureCompleter;
  bool _isPageLoading = true;
  bool _isProcessing = false;
  bool _didAttemptAutoSubmit = false;
  bool _didRequestCourseHome = false;
  bool _isWebSurfaceReady = false;
  String? _errorMessage;
  IdentityAuthWebAvailability? _webAvailability;

  @override
  void initState() {
    super.initState();
    _roamingNavigation = SsoRoamingNavigation(
      ref.read(ssoTicketParserProvider),
    );
    _webSurfaceController = widget.webSurfaceFactory(
      IdentityAuthWebCallbacks(
        onPageStarted: _onPageStarted,
        onPageFinished: _onPageFinished,
        onNavigationRequest: _onNavigationRequest,
        onJavaScriptMessage: _handleJavaScriptMessage,
        onLearnShellReady: _onLearnShellReady,
        onNavigationDiagnostic: widget.onNavigationDiagnostic,
      ),
    );
    _campusLogin = CampusLoginContinuation(
      api: ref.read(apiClientProvider),
      surface: _webSurfaceController,
      onInteractionRequired: () {
        if (!mounted) return;
        setState(() {
          _isProcessing = false;
          _isPageLoading = true;
          _didAttemptAutoSubmit = false;
        });
      },
    );
    unawaited(_initializeWebSurface());
  }

  @override
  void dispose() {
    _campusLogin.dispose();
    unawaited(_webSurfaceController.dispose());
    super.dispose();
  }

  Future<void> _initializeWebSurface() async {
    final availability = await _webSurfaceController.initialize();
    if (!mounted) {
      return;
    }

    if (!availability.isAvailable) {
      setState(() {
        _webAvailability = availability;
        _isWebSurfaceReady = false;
        _isPageLoading = false;
        _errorMessage = null;
      });
      return;
    }

    setState(() {
      _webAvailability = availability;
      _isWebSurfaceReady = true;
    });
    await _prepareLoginPage();
  }

  Future<void> _prepareLoginPage({
    bool isTrustedBrowserRefreshPass = false,
  }) async {
    if (!_isWebSurfaceReady) {
      return;
    }
    _capturedFormData = null;
    _capturedTrustedFingerGenPrint = null;
    _capturedTrustedDeviceName = null;
    _capturedSingleLoginEnabled = false;
    _submittedDifferentAccount = false;
    _didRequestTrustedBrowserEnrollment = false;
    _isTrustedBrowserRefreshPass = isTrustedBrowserRefreshPass;
    _trustedBrowserCaptureCompleter = null;
    _didAttemptAutoSubmit = false;
    _didRequestCourseHome = false;
    if (!isTrustedBrowserRefreshPass) {
      _bootstrappedUsername = null;
    }
    _canRetryEnrollment = false;
    _pendingEnrollmentResult = null;

    if (widget.request.resetBrowserContext || isTrustedBrowserRefreshPass) {
      await _webSurfaceController.clearBrowsingData();
    }

    if (!mounted) return;
    if (isTrustedBrowserRefreshPass) {
      setState(() => _isProcessing = false);
    }
    await _webSurfaceController.loadUrl(urls.idLogin());
  }

  void _onPageStarted(String _) {
    if (!mounted || _isProcessing) {
      return;
    }
    setState(() {
      _isPageLoading = true;
      _errorMessage = null;
    });
  }

  Future<void> _onPageFinished(String url) async {
    _reportNavigation('pageFinished', url);
    if (mounted && _campusLogin.isActive) {
      setState(() => _isPageLoading = false);
      await _campusLogin.onPageFinished(url);
      if (mounted && _campusLogin.isActive) await _injectCredential(url);
      return;
    }
    if (!mounted || _isProcessing || _pendingEnrollmentResult != null) {
      _reportNavigation('pageFinishedBusy', url);
      return;
    }

    setState(() {
      _isPageLoading = false;
    });

    if (ref.read(ssoTicketParserProvider).shouldAttemptFallback(url)) {
      await _fallbackCookieExtraction(Uri.parse(url));
      return;
    }

    await _injectCredential(url);
  }

  Future<void> _onLearnShellReady(String url) async {
    if (!mounted ||
        _isProcessing ||
        _campusLogin.isActive ||
        _pendingEnrollmentResult != null ||
        _didRequestCourseHome) {
      return;
    }
    _didRequestCourseHome = true;
    _reportNavigation('openCourseHome', url);
    try {
      await _webSurfaceController.loadUrl(urls.learnStudentCourseListPage());
    } catch (_) {
      _reportNavigation('openCourseHomeFailed', url);
    }
  }

  void _reportNavigation(String stage, String address, {String? readyState}) =>
      reportIdentityAuthNavigation(
        widget.onNavigationDiagnostic,
        stage,
        address,
        readyState: readyState,
      );

  Future<void> _injectCredential(String url) async {
    if (!widget.request.shouldInjectCredential) {
      return;
    }

    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.origin != urls.idPrefix ||
        uri.userInfo.isNotEmpty) {
      return;
    }

    final shouldAutoSubmit = !_didAttemptAutoSubmit;
    if (shouldAutoSubmit) {
      _didAttemptAutoSubmit = true;
    }

    try {
      await _webSurfaceController.runJavaScript(
        _buildInjectionScript(shouldAutoSubmit: shouldAutoSubmit),
      );
    } catch (_) {
      debugPrint('[LearnY] Identity auth injection failed');
    }
  }

  bool _onNavigationRequest(String url, {required bool canPreventNavigation}) {
    if (!mounted) return false;
    if (_campusLogin.isActive) return _campusLogin.shouldBlockNavigation(url);
    final instruction = _roamingNavigation.inspectNavigation(
      url,
      canPreventNavigation: canPreventNavigation,
      canConsumeTicket: !_isProcessing,
    );
    if (instruction.roamingCallback case final callback?) {
      unawaited(_handleRoamingCallback(callback));
    }
    return instruction.shouldBlockNavigation;
  }

  void _handleJavaScriptMessage(Object message) {
    try {
      final raw = switch (message) {
        final String value => jsonDecode(value) as Map<String, dynamic>,
        final Map<dynamic, dynamic> value => value.map<String, dynamic>(
          (key, value) => MapEntry(key.toString(), value),
        ),
        _ => throw const FormatException(
          'Unexpected JavaScript bridge payload',
        ),
      };
      final data = raw['data'];
      if (data is! Map) {
        return;
      }
      switch (raw['type']) {
        case 'loginForm':
          final accountMatchesInput = data['accountMatchesInput'];
          if (accountMatchesInput is bool) {
            _submittedDifferentAccount = !accountMatchesInput;
          }
          if (_submittedDifferentAccount) {
            _capturedFormData = null;
            _capturedSingleLoginEnabled = false;
            _capturedTrustedFingerGenPrint = null;
            _capturedTrustedDeviceName = null;
            _didRequestTrustedBrowserEnrollment = false;
            final completer = _trustedBrowserCaptureCompleter;
            if (completer != null && !completer.isCompleted) {
              completer.complete();
            }
            return;
          }
          _capturedFormData = _readEnrollmentFields(data);
          _capturedSingleLoginEnabled = data['singleLoginEnabled'] == true;
          return;
        case 'trustedBrowserRequested':
          if (_submittedDifferentAccount) return;
          _didRequestTrustedBrowserEnrollment = true;
          final deviceName = data['deviceName'];
          if (deviceName is String && deviceName.trim().isNotEmpty) {
            _capturedTrustedDeviceName = deviceName.trim();
          }
          return;
        case 'trustedBrowser':
          if (_submittedDifferentAccount) return;
          final token = data['fingerGenPrint'];
          if (token is! String || token.trim().isEmpty) {
            return;
          }
          _capturedTrustedFingerGenPrint = token.trim();

          final completer = _trustedBrowserCaptureCompleter;
          if (completer != null && !completer.isCompleted) {
            completer.complete();
          }
          return;
        default:
          return;
      }
    } catch (_) {
      debugPrint('[LearnY] Failed to decode identity auth payload');
    }
  }

  Future<void> _handleRoamingCallback(Uri callback) async {
    if (_isProcessing || _campusLogin.isActive) {
      return;
    }

    setState(() {
      _isProcessing = true;
      _isPageLoading = true;
      _errorMessage = null;
    });

    try {
      await _finishIdentityAuthentication(
        bootstrap: (request, payload, deferCompletion) => ref
            .read(authEntryCoordinatorProvider)
            .consumeRoamingCallback(
              request: request,
              callback: callback,
              enrollmentPayload: payload,
              deferLoginCompletion: deferCompletion,
              completeCampusSession: _campusLogin.prepare,
            ),
      );
    } on ApiError catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorMessage = _mapBootstrapApiError(error);
        _isProcessing = false;
        _isPageLoading = false;
      });
    } catch (_, stackTrace) {
      debugPrint('[LearnY] Identity ticket flow failed');
      debugPrint('$stackTrace');
      if (!mounted) {
        return;
      }
      setState(() {
        _errorMessage = '认证失败，请稍后重试';
        _isProcessing = false;
        _isPageLoading = false;
      });
    }
  }

  Future<void> _fallbackCookieExtraction(Uri readyUri) async {
    if (_isProcessing || _campusLogin.isActive) {
      return;
    }

    _reportNavigation('fallbackStarted', readyUri.toString());
    try {
      final readyPath = readyUri.path.endsWith('/')
          ? readyUri.path.substring(0, readyUri.path.length - 1)
          : readyUri.path;
      final rawPage = await _webSurfaceController.runJavaScriptReturningResult(
        '''
        (() => {
          const path = location.pathname;
          const normalizedPath = path.endsWith('/') ? path.slice(0, -1) : path;
          if (location.origin !== '${urls.learnPrefix}' ||
              normalizedPath !== ${jsonEncode(readyPath)}) {
            return JSON.stringify(null);
          }
          return JSON.stringify({
            url: location.href,
            readyState: document.readyState,
            html: document.documentElement.outerHTML,
            cookies: document.cookie
          });
        })()
        ''',
      );
      if (!mounted || _isProcessing || _campusLogin.isActive) return;
      final page = jsonDecode(_decodeStringResult(rawPage));
      if (page is! Map) {
        _reportNavigation('fallbackDocumentChanged', readyUri.toString());
        return;
      }
      final pageUrl = page['url'] as String;
      final pageUri = Uri.tryParse(pageUrl);
      if (!isLearnFallbackPageUri(pageUri) || page['html'] is! String) return;
      final SsoFallbackPageSnapshot pageSnapshot;
      final readyState = page['readyState'] as String?;
      try {
        pageSnapshot = ref
            .read(ssoFallbackPageParserProvider)
            .parse(page['html'] as String, pageUri: pageUri);
      } on SsoFallbackParseException {
        _reportNavigation(
          'fallbackPageRejected',
          pageUrl,
          readyState: readyState,
        );
        if (readyState == 'interactive') return;
        rethrow;
      }
      _reportNavigation(
        'fallbackPageVerified',
        pageUrl,
        readyState: readyState,
      );

      setState(() {
        _isProcessing = true;
        _isPageLoading = true;
        _errorMessage = null;
      });

      final cookieString =
          (await _webSurfaceController.getCookieHeaderForUrl(pageUrl)) ??
          (page['cookies'] as String);
      if (!mounted) return;

      await _finishIdentityAuthentication(
        bootstrap: (request, payload, deferCompletion) => ref
            .read(authEntryCoordinatorProvider)
            .completeFallback(
              request: request,
              pageSnapshot: pageSnapshot,
              cookieString: cookieString,
              enrollmentPayload: payload,
              deferLoginCompletion: deferCompletion,
              completeCampusSession: _campusLogin.prepare,
            ),
      );
    } on ApiError catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorMessage = _mapBootstrapApiError(error);
        _isProcessing = false;
        _isPageLoading = false;
      });
    } catch (_, stackTrace) {
      debugPrint('[LearnY] Identity fallback flow failed');
      debugPrint('$stackTrace');
      if (!mounted) {
        return;
      }
      setState(() {
        _errorMessage = '认证失败，请稍后重试';
        _isProcessing = false;
        _isPageLoading = false;
      });
    }
  }

  Future<void> _finishIdentityAuthentication({
    required Future<AuthEntryResult> Function(
      AuthEntryRequest request,
      AutoReloginEnrollmentPayload? payload,
      bool deferCompletion,
    )
    bootstrap,
  }) async {
    if (!mounted || _rejectMismatchedSettingsAttempt()) return;
    await _transferCampusIdentity();
    final payload = await _resolveEnrollmentPayloadIfNeeded();
    if (!mounted || _rejectMismatchedSettingsAttempt()) return;
    final accountMismatch = _submittedDifferentAccount;
    final shouldRefresh =
        !accountMismatch && _shouldRefreshTrustedBrowserState(payload);
    final skipEnrollment = accountMismatch || shouldRefresh;
    final pendingUsername = _bootstrappedUsername;
    final coordinator = ref.read(authEntryCoordinatorProvider);
    final result = pendingUsername != null && !accountMismatch
        ? await coordinator.configureAutoReloginForExistingSession(
            username: pendingUsername,
            enrollmentPayload: payload,
          )
        : await bootstrap(
            skipEnrollment
                ? const AuthEntryRequest.loginOnly()
                : widget.request,
            skipEnrollment ? null : payload,
            widget.request.requiresAutoRelogin,
          );
    if (!mounted) return;
    if (widget.request.requiresAutoRelogin) {
      _bootstrappedUsername = result.username;
      if (accountMismatch) {
        _pendingEnrollmentResult = AuthEntryResult(
          username: result.username,
          noticeMessage: _accountMismatchNotice,
        );
        setState(() {
          _canRetryEnrollment = false;
          _errorMessage = _accountMismatchNotice;
          _isProcessing = false;
          _isPageLoading = false;
        });
        return;
      }
      if (shouldRefresh) {
        await _startTrustedBrowserRefresh(result.username);
        return;
      }
      await _finishEnrollmentResult(result);
      return;
    }
    Navigator.of(context).pop(result);
  }

  bool _rejectMismatchedSettingsAttempt() {
    if (!_submittedDifferentAccount || widget.request.completesLogin) {
      return false;
    }
    Navigator.of(context).pop(
      AuthEntryResult(
        username: ref.read(authProvider).username ?? '',
        noticeMessage: _accountMismatchNotice,
      ),
    );
    return true;
  }

  Future<void> _finishEnrollmentResult(AuthEntryResult result) async {
    _pendingEnrollmentResult = result;
    _canRetryEnrollment = true;
    if (!result.autoReloginConfigured) {
      setState(() {
        _errorMessage = result.noticeMessage ?? '自动重新登录校验未完成，请继续验证或重试';
        _isProcessing = false;
        _isPageLoading = false;
      });
      return;
    }
    if (widget.request.completesLogin) {
      await ref
          .read(authEntryCoordinatorProvider)
          .completePendingLogin(
            result.username,
            completeCampusSession: _campusLogin.prepare,
          );
    }
    if (mounted) Navigator.of(context).pop(result);
  }

  Future<void> _retryEnrollment() async {
    final username = _bootstrappedUsername;
    if (username == null ||
        _isProcessing ||
        _campusLogin.isActive ||
        _submittedDifferentAccount) {
      return;
    }
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });
    try {
      final previousResult = _pendingEnrollmentResult;
      final result = previousResult?.autoReloginConfigured == true
          ? previousResult!
          : await ref
                .read(authEntryCoordinatorProvider)
                .configureAutoReloginForExistingSession(
                  username: username,
                  enrollmentPayload: await _resolveEnrollmentPayloadIfNeeded(),
                );
      if (mounted) await _finishEnrollmentResult(result);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = '校验暂未完成，请继续页面中的验证或重试';
        _isProcessing = false;
        _isPageLoading = false;
      });
    }
  }

  Future<AutoReloginEnrollmentPayload?>
  _resolveEnrollmentPayloadIfNeeded() async {
    if (!widget.request.requiresAutoRelogin || _submittedDifferentAccount) {
      return null;
    }

    final fields =
        _capturedFormData ?? await _readCurrentEnrollmentFieldsFromPage();
    final fingerGenPrint = fields['fingerGenPrint'] ?? '';
    final fingerGenPrint3 = fields['fingerGenPrint3'] ?? '';
    await _awaitTrustedBrowserCaptureIfNeeded(
      hasReusableFingerToken:
          fingerGenPrint.isNotEmpty || fingerGenPrint3.isNotEmpty,
    );
    if (_submittedDifferentAccount) return null;

    final input = widget.request.input!;
    final trustedToken = _capturedTrustedFingerGenPrint;
    return AutoReloginEnrollmentPayload(
      username: input.username.trim(),
      password: input.password,
      fingerPrint: fields['fingerPrint'] ?? '',
      fingerGenPrint: trustedToken ?? fingerGenPrint,
      fingerGenPrint3:
          trustedToken ??
          (fingerGenPrint3.isNotEmpty ? fingerGenPrint3 : fingerGenPrint),
      deviceName: _capturedTrustedDeviceName ?? fields['deviceName'] ?? '',
      singleLoginEnabled: _capturedSingleLoginEnabled,
    );
  }

  Future<void> _transferCampusIdentity() async {
    final header = await _webSurfaceController.getCookieHeaderForUrl(
      urls.idLogin(),
    );
    if (!mounted) return;
    final bridge = CampusCookieBridge(ref.read(apiClientProvider).cookieJar);
    if (_isTrustedBrowserRefreshPass && header?.isNotEmpty == true) {
      await bridge.importHeaders({Uri.parse(urls.idLogin()): header!});
      return;
    }
    final transferred = await bridge.importIdentitySession(header ?? '');
    if (!transferred) {
      throw const ApiError(reason: FailReason.errorSettingCookies);
    }
  }

  bool _shouldRefreshTrustedBrowserState(
    AutoReloginEnrollmentPayload? enrollmentPayload,
  ) {
    if (_isTrustedBrowserRefreshPass || !widget.request.requiresAutoRelogin) {
      return false;
    }
    // Existing SSO can skip the password form. Complete one fresh browser pass
    // before publishing authentication and disposing the enrollment route.
    return enrollmentPayload == null || enrollmentPayload.fingerPrint.isEmpty;
  }

  Future<void> _startTrustedBrowserRefresh(String username) async {
    _bootstrappedUsername = username;
    if (!mounted) {
      return;
    }

    setState(() {
      _isPageLoading = true;
      _errorMessage = null;
    });

    await _prepareLoginPage(isTrustedBrowserRefreshPass: true);
  }

  Future<void> _completeLoginWithoutEnrollment() async {
    final username = _bootstrappedUsername;
    if (username == null ||
        _isProcessing ||
        _campusLogin.isActive ||
        !mounted) {
      return;
    }
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });
    try {
      await ref
          .read(authEntryCoordinatorProvider)
          .completePendingLogin(
            username,
            completeCampusSession: _campusLogin.prepare,
          );
      if (!mounted) return;
      Navigator.of(context).pop(
        AuthEntryResult(
          username: username,
          noticeMessage: _submittedDifferentAccount
              ? _accountMismatchNotice
              : '已完成登录，可稍后在“我的”页重新启用自动重新登录',
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = '登录尚未完成，请继续页面中的验证或重试';
        _isProcessing = false;
        _isPageLoading = false;
      });
    }
  }

  Future<void> _awaitTrustedBrowserCaptureIfNeeded({
    required bool hasReusableFingerToken,
  }) async {
    if (!_didRequestTrustedBrowserEnrollment ||
        hasReusableFingerToken ||
        (_capturedTrustedFingerGenPrint ?? '').trim().isNotEmpty) {
      return;
    }

    final completer = _trustedBrowserCaptureCompleter ??= Completer<void>();
    try {
      await completer.future.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      debugPrint(
        '[LearnY] Trusted-browser capture did not arrive before timeout',
      );
    } finally {
      if (identical(_trustedBrowserCaptureCompleter, completer)) {
        _trustedBrowserCaptureCompleter = null;
      }
    }
  }

  Future<Map<String, String>> _readCurrentEnrollmentFieldsFromPage() async {
    final raw = await _webSurfaceController.runJavaScriptReturningResult('''
      (function() {
        const data = {};
        if (location.origin !== '${urls.idPrefix}') return JSON.stringify(data);
        const ids = ['fingerPrint', 'fingerGenPrint', 'fingerGenPrint3', 'deviceName'];
        for (const id of ids) {
          const element = document.getElementById(id);
          if (element && 'value' in element) {
            data[id] = element.value || '';
          }
        }
        return JSON.stringify(data);
      })();
    ''');
    return _readEnrollmentFields(jsonDecode(_decodeStringResult(raw)) as Map);
  }

  Map<String, String> _readEnrollmentFields(Map<dynamic, dynamic> data) {
    return {
      for (final key in [
        'fingerPrint',
        'fingerGenPrint',
        'fingerGenPrint3',
        'deviceName',
      ])
        if (data[key] case final String value) key: value.trim(),
    };
  }

  String _decodeStringResult(Object? raw) {
    if (raw is String) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is String) {
          return decoded;
        }
      } catch (_) {
        return raw;
      }
      return raw;
    }
    return raw.toString();
  }

  String _mapBootstrapApiError(ApiError error) {
    if (_isTrustedBrowserRefreshPass) {
      return '自动重新登录授权尚未生效，请稍后重试';
    }
    return switch (error.reason) {
      FailReason.badCredential => '统一身份账号或密码不正确',
      FailReason.errorRoaming => '学堂会话建立失败，请稍后重试',
      FailReason.invalidResponse ||
      FailReason.errorFetchFromId => '统一身份认证验证失败，请稍后重试',
      _ => '认证失败，请稍后重试',
    };
  }

  String _buildInjectionScript({required bool shouldAutoSubmit}) {
    final input = widget.request.input!;
    final username = jsonEncode(input.username);
    final password = jsonEncode(input.password);
    final autoSubmit = shouldAutoSubmit ? 'true' : 'false';

    return '''
      (function() {
        if (location.origin !== '${urls.idPrefix}') return;
        const hasBridge =
          (
            window.LearnYIdentityAuth &&
            typeof window.LearnYIdentityAuth.postMessage === 'function'
          ) ||
          (
            window.chrome &&
            window.chrome.webview &&
            typeof window.chrome.webview.postMessage === 'function'
          );

        const postMessage = function(message) {
          if (
            window.LearnYIdentityAuth &&
            typeof window.LearnYIdentityAuth.postMessage === 'function'
          ) {
            window.LearnYIdentityAuth.postMessage(message);
            return true;
          }
          if (
            window.chrome &&
            window.chrome.webview &&
            typeof window.chrome.webview.postMessage === 'function'
          ) {
            window.chrome.webview.postMessage(message);
            return true;
          }
          return false;
        };

        if (!hasBridge) {
          return false;
        }

        const username = $username;
        const password = $password;
        const shouldAutoSubmit = $autoSubmit;

        const send = function(type, data) {
          return postMessage(JSON.stringify({ type: type, data: data }));
        };

        const reportTrustedBrowserRequested = function() {
          send('trustedBrowserRequested', {
            deviceName: document.getElementById('deviceName')?.value || '',
          });
        };

        const dispatchValueChange = function(element) {
          if (!element) {
            return;
          }
          try {
            element.dispatchEvent(new Event('input', { bubbles: true }));
            element.dispatchEvent(new Event('change', { bubbles: true }));
          } catch (_) {}
        };

        const looksLikeSaveFingerUrl = function(url) {
          try {
            const target = new URL(url, window.location.href);
            return target.origin === window.location.origin &&
              target.pathname.endsWith('/b/doubleAuth/personal/saveFinger');
          } catch (_) {
            return false;
          }
        };

        const reportTrustedBrowser = function(responseText) {
          try {
            const parsed = JSON.parse(responseText || '{}');
            if (typeof parsed?.object === 'string' && parsed.object.trim()) {
              send('trustedBrowser', { fingerGenPrint: parsed.object });
            }
          } catch (_) {}
        };

        const populate = function() {
          const usernameInput = document.querySelector('#i_user');
          const passwordInput = document.querySelector('#i_pass');
          if (usernameInput) {
            usernameInput.value = username;
            usernameInput.dispatchEvent(new Event('input', { bubbles: true }));
            usernameInput.dispatchEvent(new Event('change', { bubbles: true }));
          }
          if (passwordInput) {
            passwordInput.value = password;
            dispatchValueChange(passwordInput);
          }
        };

        const hookXhr = function() {
          if (!window.XMLHttpRequest || window.XMLHttpRequest.__learnyTrustPatched) {
            return;
          }
          const trustRequests = new WeakSet();
          const originalOpen = window.XMLHttpRequest.prototype.open;
          const originalSend = window.XMLHttpRequest.prototype.send;
          window.XMLHttpRequest.prototype.open = function(method, url) {
            const result = originalOpen.apply(this, arguments);
            if (looksLikeSaveFingerUrl(url)) {
              trustRequests.add(this);
            } else {
              trustRequests.delete(this);
            }
            return result;
          };
          window.XMLHttpRequest.prototype.send = function() {
            if (trustRequests.has(this)) {
              reportTrustedBrowserRequested();
              this.addEventListener('load', function() {
                if (this.status >= 200 && this.status < 300) {
                  reportTrustedBrowser(this.responseText);
                }
              }, { once: true });
            }
            return originalSend.apply(this, arguments);
          };
          window.XMLHttpRequest.__learnyTrustPatched = true;
        };

        const hookFetch = function() {
          if (!window.fetch || window.fetch.__learnyTrustPatched) {
            return;
          }
          const originalFetch = window.fetch;
          window.fetch = function(resource) {
            const url = resource?.url ?? resource;
            if (!looksLikeSaveFingerUrl(url)) {
              return originalFetch.apply(this, arguments);
            }
            reportTrustedBrowserRequested();
            const response = originalFetch.apply(this, arguments);
            response.then(function(result) {
              if (result.ok) {
                return result.clone().text().then(reportTrustedBrowser);
              }
            }).catch(function() {});
            return response;
          };
          window.fetch.__learnyTrustPatched = true;
        };

        const hookLoginForm = function() {
          const form = document.getElementById('theform');
          if (!form || form.__learnyCaptured || document.getElementById('i_pass')?.form !== form) {
            return;
          }
          form.__learnyCaptured = true;
          form.addEventListener('formdata', function(event) {
            const accountField = document.getElementById('i_user');
            const submittedValue = accountField?.form === form ? accountField.value : '';
            const submittedAccount = typeof submittedValue === 'string' ? submittedValue.trim() : '';
            const accountMatchesInput = submittedAccount ? submittedAccount === username.trim() : null;
            if (accountMatchesInput === false) {
              send('loginForm', {accountMatchesInput: false});
              return;
            }
            const data = event.formData;
            const singleLoginEnabled = data.has('singleLogin') &&
              Array.from(form.elements).some(function(field) {
                return field.name === 'singleLogin' &&
                  field.matches('input[type="checkbox"]:checked:enabled');
              });
            send('loginForm', {
              accountMatchesInput: accountMatchesInput,
              fingerPrint: data.get('fingerPrint') || '',
              fingerGenPrint: data.get('fingerGenPrint') || '',
              fingerGenPrint3: data.get('fingerGenPrint3') || '',
              deviceName: data.get('deviceName') || '',
              singleLoginEnabled: singleLoginEnabled,
            });
          });
        };

        const tryAutoSubmit = function() {
          if (!shouldAutoSubmit || window.__learnyAutoSubmitTriggered) {
            return;
          }

          const captcha = document.getElementById('c_code');
          const captchaVisible = captcha && !captcha.classList.contains('hidden');
          if (captchaVisible) {
            return;
          }

          const form = document.getElementById('theform');
          if (!form || !document.getElementById('i_pass')) {
            return;
          }

          window.__learnyAutoSubmitTriggered = true;
          setTimeout(function() {
            if (typeof doLogin === 'function') {
              doLogin();
              return;
            }
            const loginButton = document.querySelector(
              'a.btn.btn-lg.btn-primary.btn-block'
            );
            if (loginButton) {
              loginButton.click();
            }
          }, 250);
        };

        populate();
        hookLoginForm();
        hookXhr();
        hookFetch();
        tryAutoSubmit();

        if (!window.__learnyCaptureObserver) {
          window.__learnyCaptureObserver = new MutationObserver(function() {
            hookLoginForm();
            hookXhr();
            hookFetch();
            tryAutoSubmit();
          });
          window.__learnyCaptureObserver.observe(document.documentElement, {
            childList: true,
            subtree: true,
          });
        }

        return true;
      })();
    ''';
  }

  Future<void> _openWebView2RuntimeDownload() async {
    final uri = Uri.parse(
      'https://developer.microsoft.com/en-us/microsoft-edge/webview2/',
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _buildWebSurfaceBody(BuildContext context) {
    final c = context.colors;

    if (_isProcessing) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: c.infoAccent),
            const SizedBox(height: 16),
            Text(
              _processingLabel,
              style: AppTypography.bodyMedium.copyWith(color: c.subtitle),
            ),
          ],
        ),
      );
    }

    if (!_isWebSurfaceReady) {
      final availability = _webAvailability;
      if (availability != null && !availability.isAvailable) {
        final isMissingRuntime =
            availability.status ==
            IdentityAuthWebAvailabilityStatus.missingRuntime;
        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isMissingRuntime
                      ? Icons.desktop_windows_outlined
                      : Icons.error_outline_rounded,
                  size: 34,
                  color: c.subtitle,
                ),
                const SizedBox(height: 16),
                Text(
                  availability.message ?? '认证视图初始化失败',
                  textAlign: TextAlign.center,
                  style: AppTypography.bodyMedium.copyWith(
                    color: c.subtitle,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton(
                      onPressed: () {
                        setState(() {
                          _errorMessage = null;
                          _isPageLoading = true;
                        });
                        unawaited(_initializeWebSurface());
                      },
                      child: const Text('重新尝试'),
                    ),
                    if (isMissingRuntime)
                      OutlinedButton(
                        onPressed: _openWebView2RuntimeDownload,
                        child: const Text('安装 WebView2'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      }

      return Center(child: CircularProgressIndicator(color: c.infoAccent));
    }

    return _webSurfaceController.buildView();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '关闭认证',
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(_appBarTitle),
        bottom: _isPageLoading
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(
                  minHeight: 2,
                  color: c.infoAccent,
                ),
              )
            : null,
      ),
      body: Column(
        children: [
          if (widget.request.requiresAutoRelogin && !_isProcessing)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                _appBarSubtitle,
                style: AppTypography.bodyMedium.copyWith(color: c.subtitle),
              ),
            ),
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: StudySurface(
                tone: StudyTone.rose,
                radius: 14,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: Text(
                    _errorMessage!,
                    style: AppTypography.bodySmall.copyWith(
                      color: AppColors.error,
                    ),
                  ),
                ),
              ),
            ),
          if (_bootstrappedUsername != null &&
              !_isProcessing &&
              !_campusLogin.isActive &&
              (_canRetryEnrollment || _errorMessage != null))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(
                spacing: 12,
                children: [
                  if (!_submittedDifferentAccount)
                    TextButton(
                      onPressed: _retryEnrollment,
                      child: const Text('重试校验'),
                    ),
                  if (widget.request.completesLogin &&
                      _pendingEnrollmentResult?.autoReloginConfigured != true)
                    TextButton(
                      onPressed: _completeLoginWithoutEnrollment,
                      child: const Text('先完成登录'),
                    ),
                ],
              ),
            ),
          Expanded(child: _buildWebSurfaceBody(context)),
        ],
      ),
    );
  }

  String get _appBarTitle {
    return switch (widget.request.mode) {
      AuthEntryMode.loginOnly => '统一身份认证',
      AuthEntryMode.loginAndEnableAutoRelogin => '统一身份认证',
      AuthEntryMode.enableAutoRelogin => '验证统一身份',
    };
  }

  String get _appBarSubtitle {
    if (_isProcessing) {
      return _processingLabel;
    }
    if (_isTrustedBrowserRefreshPass) {
      return '正在刷新信任设备授权，如再次出现验证码请继续完成';
    }
    return widget.request.requiresAutoRelogin
        ? '如出现验证码或信任设备提示，请在页面中完成'
        : '如出现验证码，请在页面中完成';
  }

  String get _processingLabel {
    if (_isTrustedBrowserRefreshPass) {
      return '正在完成自动重新登录校验...';
    }
    if (!widget.request.requiresAutoRelogin) {
      return '正在建立安全会话...';
    }
    return '正在建立会话并校验自动重新登录...';
  }
}
