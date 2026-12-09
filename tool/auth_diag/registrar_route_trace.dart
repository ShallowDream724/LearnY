import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;

enum _Route {
  learnRegistrarTicket,
  registrarLogin,
  registrarCalendar,
  registrarSsoFailure,
  registrarTimeout,
  registrarCleartextRedirect,
  registrarOther,
  identityLoginForm,
  identityCheck,
  identityCheckSingle,
  identityDoubleAuth,
  identityCallback,
  identityOther,
  oauthEntry,
  oauthCallback,
  oauthLoadBalancer,
  oauthOther,
  webVpnEntry,
  webVpnLogin,
  webVpnRegistrarLogin,
  webVpnRegistrarCalendar,
  webVpnRegistrarSsoFailure,
  webVpnRegistrarTimeout,
  webVpnOther,
  external,
  unresolvedRedirect,
  none,
}

enum _Page {
  identityVerification,
  loginForm,
  loginExpired,
  registrarMenu,
  other,
}

/// Observes responses from the diagnostic's production Dio instance. Only
/// fixed route/page labels, template vocabulary, and numeric counts leave here.
final class RegistrarRouteTrace extends Interceptor {
  RegistrarRouteTrace(this.report);

  final void Function(String status, Map<String, Object?> fields) report;

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    try {
      _traceResponse(response);
    } catch (_) {
      // Diagnostics must never delay or change a production request.
    }
    handler.next(response);
  }

  @override
  void onError(DioException error, ErrorInterceptorHandler handler) {
    try {
      final response = error.response;
      if (response != null) {
        _traceResponse(response);
      } else {
        final source = error.requestOptions.uri;
        final fields = _describeRoute(source, null);
        if (fields != null) {
          report('transportFailure', {...fields, 'transport': error.type.name});
        }
      }
    } catch (_) {
      // Preserve the original request failure if inspecting it fails.
    }
    handler.next(error);
  }

  void _traceResponse(Response<dynamic> response) {
    var source = response.requestOptions.uri;
    for (final redirect in response.redirects) {
      final target = source.resolveUri(redirect.location);
      final fields = _describeRoute(source, target);
      if (fields != null) {
        report('response', {...fields, 'httpStatus': redirect.statusCode});
      }
      source = target;
    }

    final location = response.headers['location']?.firstOrNull;
    final target = location == null ? null : _resolve(source, location);
    final fields = _describeRoute(
      source,
      target,
      hadLocation: location != null,
    );
    if (fields == null) return;
    final data = response.data;
    report('response', {
      ...fields,
      'httpStatus': response.statusCode,
      if (response.statusCode == 200 &&
          _route(source) != _Route.learnRegistrarTicket &&
          data is String &&
          data.trimLeft().startsWith('<'))
        ..._describeHtml(source, data),
    });
  }
}

Map<String, Object?>? _describeRoute(
  Uri source,
  Uri? target, {
  bool hadLocation = false,
}) {
  final origin = _route(source);
  if (origin == _Route.external) return null;
  final destination = target == null
      ? (hadLocation ? _Route.unresolvedRedirect : _Route.none)
      : _route(target);
  return {
    'source': origin.name,
    'target': destination.name,
    if (destination == _Route.registrarCleartextRedirect && target != null)
      'targetRegistrarEndpoint': _registrarPath(target.path).name,
    if (_isUnknownOfficialPath(origin))
      'sourcePathTemplate': _pathTemplate(source),
    if (target != null && _isUnknownOfficialPath(destination))
      'targetPathTemplate': _pathTemplate(target),
  };
}

_Route _route(Uri uri) {
  if (uri.scheme == 'http' &&
      uri.host == 'zhjw.cic.tsinghua.edu.cn' &&
      uri.port == 80 &&
      uri.userInfo.isEmpty) {
    return _Route.registrarCleartextRedirect;
  }
  if (uri.scheme != 'https' || uri.port != 443 || uri.userInfo.isNotEmpty) {
    return _Route.external;
  }
  final path = uri.path.replaceAll(RegExp(r';[^/]*'), '');
  return switch (uri.host) {
    'learn.tsinghua.edu.cn' when path == '/b/wlxt/common/auth/gnt' =>
      _Route.learnRegistrarTicket,
    'zhjw.cic.tsinghua.edu.cn' => _registrarPath(path),
    'id.tsinghua.edu.cn' => switch (path) {
      '/do/off/ui/auth/login/check' => _Route.identityCheck,
      '/do/off/ui/auth/login/checkSingle' => _Route.identityCheckSingle,
      '/thu-oauth/callback' => _Route.identityCallback,
      _ when path.startsWith('/do/off/ui/auth/login/form/') =>
        _Route.identityLoginForm,
      _ when path.startsWith('/b/doubleAuth/') => _Route.identityDoubleAuth,
      _ => _Route.identityOther,
    },
    'oauth.tsinghua.edu.cn' => switch (path) {
      '/thu-oauth/auth' => _Route.oauthEntry,
      '/thu-oauth/callback' => _Route.oauthCallback,
      _ when path.startsWith('/lb-auth/') => _Route.oauthLoadBalancer,
      _ => _Route.oauthOther,
    },
    'webvpn.tsinghua.edu.cn' => _webVpnPath(path),
    _ => _Route.external,
  };
}

_Route _registrarPath(String path) => switch (path) {
  '/j_acegi_login.do' => _Route.registrarLogin,
  '/jxmh_out.do' => _Route.registrarCalendar,
  '/sso_fail.jsp' => _Route.registrarSsoFailure,
  '/timeout.jsp' => _Route.registrarTimeout,
  _ => _Route.registrarOther,
};

_Route _webVpnPath(String path) {
  if (path.isEmpty || path == '/') return _Route.webVpnEntry;
  if (path == '/login') return _Route.webVpnLogin;
  final forwarded = RegExp(r'^/https?/[^/]+(/.*)$').firstMatch(path)?.group(1);
  return switch (_registrarPath(forwarded ?? '')) {
    _Route.registrarLogin => _Route.webVpnRegistrarLogin,
    _Route.registrarCalendar => _Route.webVpnRegistrarCalendar,
    _Route.registrarSsoFailure => _Route.webVpnRegistrarSsoFailure,
    _Route.registrarTimeout => _Route.webVpnRegistrarTimeout,
    _ => _Route.webVpnOther,
  };
}

bool _isUnknownOfficialPath(_Route route) => switch (route) {
  _Route.registrarOther ||
  _Route.identityOther ||
  _Route.oauthOther ||
  _Route.webVpnOther => true,
  _ => false,
};

String _pathTemplate(Uri uri) {
  const vocabulary = {
    'https',
    'http',
    'auth',
    'callback',
    'home',
    'index',
    'login',
    'portal',
    'sso',
    'thu-oauth',
  };
  final segments = uri.pathSegments.where((part) => part.isNotEmpty).toList();
  return '/${[for (final segment in segments.take(4))
    if (vocabulary.contains(segment)) segment else ':segment', if (segments.length > 4) ':rest'].join('/')}';
}

Uri? _resolve(Uri source, String value) {
  final target = Uri.tryParse(value);
  return target == null ? null : source.resolveUri(target);
}

Map<String, Object?> _describeHtml(Uri source, String data) {
  final page = html.parse(data);
  final title = page.querySelector('title')?.text.trim();
  final isLoginForm =
      page.querySelector(
        r'input[type="password"], #sm2publicKey, form[action$="checkSingle"]',
      ) !=
      null;
  final text = page.body?.text ?? '';
  final kind = switch (title) {
    '二次认证' || '清华大学统一身份认证-二次认证' => _Page.identityVerification,
    _ when isLoginForm => _Page.loginForm,
    _ when text.contains('用户登陆超时') || text.contains('用户登录超时') =>
      _Page.loginExpired,
    '清华大学教务系统' || '清华大学综合教务系统' => _Page.registrarMenu,
    _ => _Page.other,
  };

  final anchors = page.querySelectorAll('a[href]');
  final callbacks = <Uri, _Route>{};
  for (final anchor in anchors) {
    final target = _resolve(source, anchor.attributes['href']!);
    if (target == null) continue;
    final kind = _route(target);
    if (kind == _Route.identityCallback ||
        kind == _Route.oauthCallback ||
        kind == _Route.oauthLoadBalancer) {
      callbacks[target] = kind;
    }
  }
  return {
    'page': kind.name,
    'anchorCount': anchors.length,
    'knownCallbackCount': callbacks.length,
    if (callbacks.isNotEmpty)
      'knownCallbackTargets': callbacks.values
          .map((route) => route.name)
          .toSet()
          .toList(),
  };
}
