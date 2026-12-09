import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:charset/charset.dart';
import 'package:html/parser.dart' as html;

import 'models.dart';
import 'urls.dart' as urls;
import 'utils.dart';

enum RegistrarFailure {
  ticket,
  authorization,
  campusAccess,
  identityVerification,
  recoveryDeferred,
  unavailable,
  invalidCalendar,
}

class RegistrarException implements Exception {
  const RegistrarException(
    this.failure, {
    this.loginUri,
    this.browserEntryUri,
    this.retryAfter,
  });
  final RegistrarFailure failure;
  final Uri? loginUri;
  final Uri? browserEntryUri;
  final Duration? retryAfter;
  @override
  String toString() => 'RegistrarException(${failure.name})';
}

/// Service sessions share campus identity, but a registrar failure must not
/// invalidate an otherwise healthy Learn session.
class RegistrarCalendarApi {
  RegistrarCalendarApi({
    required this.dio,
    required this.fetchTicket,
    this.authenticateIdentity,
  });
  final Dio dio;
  final Future<String> Function() fetchTicket;
  final Future<Response<String>?> Function(Uri loginUri)? authenticateIdentity;
  String? _gatewayPrefix;
  bool _didAuthenticateIdentity = false;
  Uri? _identityLoginUri;
  Uri? _browserEntryUri;
  bool _sessionEstablished = false;
  Future<void> _tail = Future.value();

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final task = _tail.then((_) => action());
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return task;
  }

  /// Invalidate service routing after an explicit new account/login. Network
  /// changes are discovered from real responses, not inferred from Wi-Fi/VPN.
  void invalidateSession() {
    _sessionEstablished = false;
    _gatewayPrefix = null;
  }

  Future<void> establishSession() => _enqueue(() async {
    _didAuthenticateIdentity = false;
    await _establishSession();
  });

  Future<void> _establishSession() async {
    if (_sessionEstablished) return;
    _gatewayPrefix = null;
    _identityLoginUri = null;
    _browserEntryUri = null;
    final ticket = parseRegistrarTicket(await fetchTicket());
    _verify(
      await _follow(_throughGateway(urls.registrarAuth(ticket))),
      landingPage: true,
    );
    _sessionEstablished = true;
  }

  Future<List<CalendarEvent>> getCalendar(
    String start,
    String end, {
    bool graduate = false,
  }) => _enqueue(() => _getCalendar(start, end, graduate: graduate));

  Future<List<CalendarEvent>> _getCalendar(
    String start,
    String end, {
    required bool graduate,
  }) async {
    _didAuthenticateIdentity = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _establishSession();
        final calendarUrl = urls.registrarCalendar(
          start,
          end,
          graduate: graduate,
          callbackName: jsonpExtractorName,
        );
        final hadAuthenticated = _didAuthenticateIdentity;
        final response = await _follow(_throughGateway(calendarUrl));
        _verify(response);
        try {
          return parseRegistrarCalendar(response.data.toString());
        } on RegistrarException catch (error) {
          // A session renewed from a calendar URL may land on the service home
          // page. Re-enter the service once before repeating the data request.
          if (!hadAuthenticated &&
              _didAuthenticateIdentity &&
              error.failure == RegistrarFailure.invalidCalendar) {
            throw const RegistrarException(RegistrarFailure.authorization);
          }
          rethrow;
        }
      } on RegistrarException catch (error) {
        // A busy gateway does not expire the already established session.
        // A transport exception likewise propagates without changing it.
        if (error.failure != RegistrarFailure.unavailable) {
          _sessionEstablished = false;
        }
        if (error.failure == RegistrarFailure.recoveryDeferred &&
            error.retryAfter != null &&
            attempt == 0) {
          // Keep the shared queue occupied while waiting; don't turn pacing
          // into a manual-login warning or let queued dates submit in parallel.
          await Future<void>.delayed(error.retryAfter!);
          _didAuthenticateIdentity = false;
          continue;
        }
        if (error.failure != RegistrarFailure.authorization || attempt == 1) {
          rethrow;
        }
      }
    }
    throw const RegistrarException(RegistrarFailure.authorization);
  }

  String _throughGateway(String url) {
    final direct = Uri.parse(url);
    return _gatewayPrefix == null
        ? url
        : direct
              .replace(
                host: 'webvpn.tsinghua.edu.cn',
                path: '$_gatewayPrefix${direct.path}',
              )
              .toString();
  }

  Future<Response<String>> _follow(String url) async {
    var uri = Uri.parse(url);
    final registrarHost = Uri.parse(urls.registrarPrefix).host;
    final allowedHosts = {
      registrarHost,
      Uri.parse(urls.idPrefix).host,
      'oauth.tsinghua.edu.cn',
      'webvpn.tsinghua.edu.cn',
    };
    for (var hop = 0; hop < 10; hop++) {
      // The campus gateway may authenticate via OAuth before entering registrar.
      if (!allowedHosts.contains(uri.host) ||
          uri.scheme != 'https' ||
          uri.port != 443 ||
          uri.userInfo.isNotEmpty) {
        throw const RegistrarException(RegistrarFailure.authorization);
      }
      // A browser has a separate cookie store. Re-enter the service login so
      // its OAuth state/return target is established in that same browser.
      if (uri.host == 'webvpn.tsinghua.edu.cn' && uri.path == '/login') {
        _browserEntryUri = uri;
      } else if (_browserEntryUri == null &&
          uri.host == 'oauth.tsinghua.edu.cn' &&
          uri.path == '/thu-oauth/auth') {
        _browserEntryUri = uri;
      }
      var response = await dio.get<String>(
        uri.toString(),
        options: Options(
          followRedirects: false,
          validateStatus: (_) => true,
          responseType: ResponseType.plain,
          responseDecoder: (bytes, options, body) {
            final contentType =
                body.headers[Headers.contentTypeHeader]
                    ?.join(';')
                    .toLowerCase() ??
                '';
            return contentType.contains('gbk') || contentType.contains('gb2312')
                ? gbk.decode(bytes, allowMalformed: true)
                : utf8.decode(bytes, allowMalformed: true);
          },
        ),
      );
      if (uri.host == Uri.parse(urls.idPrefix).host &&
          uri.path.startsWith('/do/off/ui/auth/login/form/')) {
        _identityLoginUri = uri;
      }
      if (_identityLoginUri == uri &&
          response.statusCode == 200 &&
          !_didAuthenticateIdentity &&
          _isIdentityChallenge(response.data ?? '')) {
        _didAuthenticateIdentity = true;
        final authenticated = await authenticateIdentity?.call(uri);
        if (authenticated != null) {
          response = authenticated;
          uri = response.requestOptions.uri;
        }
      }
      final status = response.statusCode ?? 0;
      if (status >= 500 || status == 429) {
        throw const RegistrarException(RegistrarFailure.unavailable);
      }
      if (status >= 300 && status < 400) {
        final location = response.headers.value('location');
        if (location == null) {
          throw const RegistrarException(RegistrarFailure.invalidCalendar);
        }
        var next = uri.resolve(location);
        // On campus the registrar emits absolute HTTP locations for its own
        // pages. Request the same resource through its existing HTTPS origin.
        if (uri.host == registrarHost &&
            next.scheme == 'http' &&
            next.host == registrarHost &&
            next.port == 80 &&
            next.userInfo.isEmpty) {
          next = next.replace(scheme: 'https', port: 443);
        }
        _rememberGateway(next);
        uri = next;
        continue;
      }
      if (status == 200 &&
          {
            Uri.parse(urls.idPrefix).host,
            'oauth.tsinghua.edu.cn',
          }.contains(uri.host)) {
        final continuation = _identityContinuation(uri, response.data ?? '');
        if (continuation != null) {
          _rememberGateway(continuation);
          uri = continuation;
          continue;
        }
      }
      final gatewayContent =
          uri.host == 'webvpn.tsinghua.edu.cn' &&
          _gatewayPrefix != null &&
          uri.path.startsWith('$_gatewayPrefix/');
      if (uri.host != registrarHost && !gatewayContent) {
        if (uri.host == Uri.parse(urls.idPrefix).host &&
            _identityLoginUri != null &&
            status == 200 &&
            (_didAuthenticateIdentity ||
                _isIdentityChallenge(response.data ?? ''))) {
          throw RegistrarException(
            RegistrarFailure.identityVerification,
            loginUri: _identityLoginUri,
            browserEntryUri: _browserEntryUri,
          );
        }
        throw RegistrarException(
          _gatewayPrefix != null
              ? RegistrarFailure.campusAccess
              : RegistrarFailure.authorization,
        );
      }
      return response;
    }
    throw const RegistrarException(RegistrarFailure.authorization);
  }

  void _rememberGateway(Uri uri) {
    if (uri.host != 'webvpn.tsinghua.edu.cn') return;
    final match = RegExp(
      r'^(/(?:http|https)/[^/]+)/j_acegi_login\.do$',
    ).firstMatch(uri.path);
    if (match != null) _gatewayPrefix = match[1];
    final gateway = RegExp(r'^(/(?:http|https)/([^/]+))/').firstMatch(uri.path);
    if (gateway != null && _gatewayPrefix?.split('/').last == gateway[2]) {
      _gatewayPrefix = gateway[1];
    }
  }

  bool _isIdentityChallenge(String source) =>
      html
              .parse(source)
              .querySelector(
                r'input[type="password"], #sm2publicKey, form[action$="checkSingle"]',
              ) !=
          null ||
      source.contains('checkSingle');

  Uri? _identityContinuation(Uri uri, String source) {
    final page = html.parse(source);
    if (page.querySelector('input[type="password"]') != null) return null;
    final destinations = <Uri>{};
    for (final anchor in page.querySelectorAll('a[href]')) {
      final target = uri.resolve(anchor.attributes['href']!);
      if (target.scheme != 'https') continue;
      final identityCallback =
          target.host == Uri.parse(urls.idPrefix).host &&
          target.path == '/thu-oauth/callback';
      final oauthCallback =
          target.host == 'oauth.tsinghua.edu.cn' &&
          (target.path == '/thu-oauth/callback' ||
              target.path.startsWith('/lb-auth/'));
      if (identityCallback || oauthCallback) destinations.add(target);
    }
    // The SSO success page uses a callback anchor instead of an HTTP redirect.
    // Do not follow unrelated links or execute scripts from the login page.
    return destinations.length == 1 ? destinations.single : null;
  }

  void _verify(Response<String> response, {bool landingPage = false}) {
    final path = response.requestOptions.uri.path;
    if (path.endsWith('/sso_fail.jsp') || path.endsWith('/timeout.jsp')) {
      // The service ticket can be lost/consumed while WebVPN establishes its
      // own session. Renew the registrar ticket once, using the existing VPN.
      throw const RegistrarException(RegistrarFailure.authorization);
    }
    final status = response.statusCode ?? 0;
    if (status == 401 || status == 403) {
      throw const RegistrarException(RegistrarFailure.authorization);
    }
    if (status >= 500 || status == 429) {
      throw const RegistrarException(RegistrarFailure.unavailable);
    }
    if (status != 200) {
      throw const RegistrarException(RegistrarFailure.invalidCalendar);
    }
    final body = response.data?.trimLeft() ?? '';
    if (body.startsWith('<')) {
      final page = html.parse(body);
      final text = page.body?.text ?? '';
      if ((text.contains('用户登陆超时') || text.contains('用户登录超时')) &&
          !(landingPage && text.contains('或访问内容不存在'))) {
        throw const RegistrarException(RegistrarFailure.authorization);
      }
      if (page.querySelector(
            'input[type="password"], input[name="j_password"], #i_pass',
          ) !=
          null) {
        throw const RegistrarException(RegistrarFailure.authorization);
      }
    }
  }
}

String parseRegistrarTicket(String raw) {
  var ticket = raw.trim();
  try {
    final decoded = jsonDecode(ticket);
    if (decoded is! String) {
      throw const RegistrarException(RegistrarFailure.ticket);
    }
    ticket = decoded.trim();
  } on FormatException {
    // The service also supports an unquoted opaque ticket.
    if (ticket.startsWith("'") && ticket.endsWith("'") && ticket.length > 2) {
      ticket = ticket.substring(1, ticket.length - 1);
    }
  }
  if (ticket.isEmpty ||
      RegExp(r'[\s<>"{}\[\]]').hasMatch(ticket) ||
      ticket == 'null') {
    throw const RegistrarException(RegistrarFailure.ticket);
  }
  return ticket;
}

List<CalendarEvent> parseRegistrarCalendar(String raw) {
  try {
    final decoded = extractJSONPResult(raw);
    if (decoded is! List) {
      throw const RegistrarException(RegistrarFailure.invalidCalendar);
    }
    return decoded.map((value) {
      if (value is! Map || value['nq'] == null || value['nr'] == null) {
        throw const RegistrarException(RegistrarFailure.invalidCalendar);
      }
      return CalendarEvent(
        location: value['dd']?.toString() ?? '',
        status: value['fl']?.toString() ?? '',
        startTime: value['kssj']?.toString() ?? '',
        endTime: value['jssj']?.toString() ?? '',
        date: value['nq'].toString(),
        courseName: value['nr'].toString(),
      );
    }).toList();
  } on RegistrarException {
    rethrow;
  } catch (_) {
    throw const RegistrarException(RegistrarFailure.invalidCalendar);
  }
}
