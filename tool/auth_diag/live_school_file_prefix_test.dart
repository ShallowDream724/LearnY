import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/api/learn_api.dart';
import 'package:learn_y/core/api/models.dart';

import 'live_school_file_prefix.dart';

void main() {
  const download = 'https://learn.tsinghua.edu.cn/file?sample=private';

  test(
    'reads a bounded prefix and cancels an open attachment stream',
    () async {
      final api = Learn2018Helper();
      addTearDown(api.dio.close);
      final cancelled = Completer<void>();
      final stream = StreamController<Uint8List>(onCancel: cancelled.complete);
      addTearDown(stream.close);
      stream.onListen = () => stream.add(Uint8List(8192));
      final adapter = _Adapter(
        ResponseBody(
          stream.stream,
          206,
          headers: {
            'content-disposition': ['attachment; filename="private-name"'],
          },
        ),
      );
      api.dio.httpClientAdapter = adapter;
      final reports = <Map<String, Object?>>[];

      await probeCourseFilePrefix(api, [_CourseFile(download)], (
        stage,
        status,
        clock, [
        fields,
      ]) {
        reports.add({'stage': stage, 'status': status, ...?fields});
      });

      expect(adapter.requests.single.headers['range'], 'bytes=0-4095');
      await cancelled.future.timeout(const Duration(seconds: 2));
      expect(reports.single, {
        'stage': 'courseFilePrefix',
        'status': 'ok',
        'httpStatus': 206,
        'authenticatedFile': true,
        'receivedPrefix': true,
      });
    },
  );

  test('does not follow a file response across origins', () async {
    final api = Learn2018Helper();
    addTearDown(api.dio.close);
    final adapter = _Adapter(
      ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://example.invalid/file?secret=private'],
        },
      ),
    );
    api.dio.httpClientAdapter = adapter;
    final reports = <Map<String, Object?>>[];

    await probeCourseFilePrefix(api, [_CourseFile(download)], (
      stage,
      status,
      clock, [
      fields,
    ]) {
      reports.add({'stage': stage, 'status': status, ...?fields});
    });

    expect(adapter.requests, hasLength(1));
    expect(reports.single, {
      'stage': 'courseFilePrefix',
      'status': 'failed',
      'httpStatus': 302,
      'authenticatedFile': false,
      'receivedPrefix': false,
    });
  });
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.response);

  final ResponseBody response;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return response;
  }

  @override
  void close({bool force = false}) {}
}

class _CourseFile implements CourseFile {
  const _CourseFile(this.downloadUrl);

  @override
  final String downloadUrl;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
