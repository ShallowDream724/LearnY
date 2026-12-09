import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'registrar_route_trace.dart';

void main() {
  test('uses fixed route names and templates for redirects', () async {
    final rows = <Map<String, Object?>>[];
    final dio = Dio(BaseOptions(validateStatus: (_) => true));
    addTearDown(dio.close);
    dio.interceptors.add(
      RegistrarRouteTrace((status, fields) => rows.add(fields)),
    );
    dio.httpClientAdapter = _Adapter(
      ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': [
            'https://webvpn.tsinghua.edu.cn/https/private-key/home?ticket=private-ticket',
          ],
          'set-cookie': ['session=private-cookie'],
        },
      ),
    );

    await dio.get<void>(
      'https://zhjw.cic.tsinghua.edu.cn/j_acegi_login.do?ticket=private-code',
    );
    expect(rows, [
      {
        'source': 'registrarLogin',
        'target': 'webVpnOther',
        'targetPathTemplate': '/https/:segment/home',
        'httpStatus': 302,
      },
    ]);
  });

  test('marks a same-host HTTP registrar location as a downgrade', () async {
    final rows = <Map<String, Object?>>[];
    final dio = Dio(BaseOptions(validateStatus: (_) => true));
    addTearDown(dio.close);
    dio.interceptors.add(
      RegistrarRouteTrace((status, fields) => rows.add(fields)),
    );
    dio.httpClientAdapter = _Adapter(
      ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': [
            'http://zhjw.cic.tsinghua.edu.cn/jxmh_out.do?ticket=private-ticket',
          ],
        },
      ),
    );

    await dio.get<void>('https://zhjw.cic.tsinghua.edu.cn/j_acegi_login.do');
    expect(rows.single, {
      'source': 'registrarLogin',
      'target': 'registrarCleartextRedirect',
      'targetRegistrarEndpoint': 'registrarCalendar',
      'httpStatus': 302,
    });
  });

  test(
    'counts only recognized callback anchors and omits HTML values',
    () async {
      final rows = <Map<String, Object?>>[];
      final dio = Dio();
      addTearDown(dio.close);
      dio.interceptors.add(
        RegistrarRouteTrace((status, fields) => rows.add(fields)),
      );
      dio.httpClientAdapter = _Adapter(
        ResponseBody.fromString('''
      <html><title>Private username</title><body>
        <a href="/thu-oauth/callback?state=private-state">Continue</a>
        <a href="/thu-oauth/callback?state=private-state">Duplicate</a>
        <a href="https://oauth.tsinghua.edu.cn/lb-auth/private-key">Login</a>
        <a href="https://example.invalid/thu-oauth/callback">External</a>
      </body></html>
      ''', 200),
      );

      await dio.get<String>(
        'https://id.tsinghua.edu.cn/do/off/ui/auth/login/check',
        options: Options(responseType: ResponseType.plain),
      );
      expect(rows, [
        {
          'source': 'identityCheck',
          'target': 'none',
          'httpStatus': 200,
          'page': 'other',
          'anchorCount': 4,
          'knownCallbackCount': 2,
          'knownCallbackTargets': ['identityCallback', 'oauthLoadBalancer'],
        },
      ]);
    },
  );
}

class _Adapter implements HttpClientAdapter {
  const _Adapter(this.response);

  final ResponseBody response;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => response;

  @override
  void close({bool force = false}) {}
}
