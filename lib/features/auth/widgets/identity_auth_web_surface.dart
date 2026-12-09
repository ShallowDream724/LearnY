import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/api/session_page_detection.dart';
import '../../../core/api/urls.dart' as urls;
import '../../../core/auth/sso_fallback_page_parser.dart';
import 'identity_auth_web_surface_mobile.dart';
import 'identity_auth_web_surface_windows.dart';

typedef IdentityAuthPageStartedCallback = void Function(String url);
typedef IdentityAuthPageFinishedCallback = Future<void> Function(String url);
typedef IdentityAuthNavigationRequestCallback =
    bool Function(String url, {required bool canPreventNavigation});
typedef IdentityAuthJavaScriptMessageCallback = void Function(Object message);
typedef IdentityAuthNavigationDiagnosticCallback =
    void Function(Map<String, Object> event);

void reportIdentityAuthNavigation(
  IdentityAuthNavigationDiagnosticCallback? observer,
  String stage,
  String? address, {
  String? readyState,
  bool? hasCourseFrame,
  bool? hasLogoutLink,
  bool? hasCourseHomeLink,
  bool? hasPasswordForm,
}) {
  if (!kDebugMode || observer == null) return;
  final uri = address == null ? null : Uri.tryParse(address);
  final page = switch (uri) {
    null => 'unavailable',
    final uri when isLearnFallbackPageUri(uri) => 'learnCourseHome',
    final uri when isLearnLoginUri(uri) => 'learnLogin',
    final uri when urls.isLearnRoamingEndpoint(uri) => 'learnRoamingCallback',
    final uri when isLearnAssetUri(uri) => switch (uri.path) {
      '/' => 'learnRoot',
      '/f/redirectByStuOrTeacher' => 'learnRoleRedirect',
      _ => 'learnOther',
    },
    final uri when uri.host == 'id.tsinghua.edu.cn' => 'identity',
    _ => 'other',
  };
  observer({
    'stage': stage,
    'page': page,
    if (readyState != null)
      'readyState': switch (readyState) {
        'loading' || 'interactive' || 'complete' => readyState,
        _ => 'unknown',
      },
    'hasCourseFrame': ?hasCourseFrame,
    'hasLogoutLink': ?hasLogoutLink,
    'hasCourseHomeLink': ?hasCourseHomeLink,
    'hasPasswordForm': ?hasPasswordForm,
  });
}

class IdentityAuthWebCallbacks {
  const IdentityAuthWebCallbacks({
    required this.onPageStarted,
    required this.onPageFinished,
    required this.onNavigationRequest,
    required this.onJavaScriptMessage,
    this.onLearnShellReady,
    this.onNavigationDiagnostic,
  });

  final IdentityAuthPageStartedCallback onPageStarted;
  final IdentityAuthPageFinishedCallback onPageFinished;
  final IdentityAuthNavigationRequestCallback onNavigationRequest;
  final IdentityAuthJavaScriptMessageCallback onJavaScriptMessage;
  final IdentityAuthPageFinishedCallback? onLearnShellReady;
  final IdentityAuthNavigationDiagnosticCallback? onNavigationDiagnostic;
}

enum IdentityAuthWebAvailabilityStatus {
  available,
  missingRuntime,
  unavailable,
}

class IdentityAuthWebAvailability {
  const IdentityAuthWebAvailability._({required this.status, this.message});

  const IdentityAuthWebAvailability.available()
    : this._(status: IdentityAuthWebAvailabilityStatus.available);

  const IdentityAuthWebAvailability.missingRuntime(String message)
    : this._(
        status: IdentityAuthWebAvailabilityStatus.missingRuntime,
        message: message,
      );

  const IdentityAuthWebAvailability.unavailable(String message)
    : this._(
        status: IdentityAuthWebAvailabilityStatus.unavailable,
        message: message,
      );

  final IdentityAuthWebAvailabilityStatus status;
  final String? message;

  bool get isAvailable => status == IdentityAuthWebAvailabilityStatus.available;
}

abstract class IdentityAuthWebSurfaceController {
  Future<IdentityAuthWebAvailability> initialize();

  Future<void> clearBrowsingData();

  Future<void> loadUrl(String url);

  Future<void> runJavaScript(String script);

  Future<Object?> runJavaScriptReturningResult(String script);

  Future<String?> getCookieHeaderForUrl(String url);

  Widget buildView();

  Future<void> dispose();
}

IdentityAuthWebSurfaceController createIdentityAuthWebSurfaceController(
  IdentityAuthWebCallbacks callbacks,
) {
  return switch (defaultTargetPlatform) {
    TargetPlatform.windows => WindowsIdentityAuthWebSurfaceController(
      callbacks,
    ),
    _ => MobileIdentityAuthWebSurfaceController(callbacks),
  };
}
