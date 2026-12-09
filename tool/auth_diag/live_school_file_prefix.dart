import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:learn_y/core/api/learn_api.dart';
import 'package:learn_y/core/api/models.dart';

import 'live_school_reads.dart';

const _prefixLimit = 4096;

Future<void> probeCourseFilePrefix(
  Learn2018Helper api,
  List<CourseFile> files,
  SchoolReadReport report,
) async {
  final clock = Stopwatch()..start();
  final asset = files
      .map((file) => Uri.tryParse(file.downloadUrl))
      .whereType<Uri>()
      .where(
        (uri) =>
            isLearnAssetUri(uri) &&
            !isLearnLoginUri(uri) &&
            !isIdentityLoginUri(uri),
      )
      .firstOrNull;
  if (asset == null) {
    report('courseFilePrefix', 'noSameOriginSample', clock);
    return;
  }

  var uri = withLearnAssetCsrf(asset, api.getCSRFToken());
  int? status;
  var receivedPrefix = false;
  var authenticatedFile = false;
  var cancellation = CancelToken();
  var expired = false;
  final timer = Timer(const Duration(seconds: 12), () {
    expired = true;
    cancellation.cancel();
  });
  try {
    for (var hop = 0; hop <= 2; hop++) {
      final response = await api.dio.getUri<ResponseBody>(
        uri,
        cancelToken: cancellation,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          headers: const {'Range': 'bytes=0-4095'},
          validateStatus: (_) => true,
        ),
      );
      status = response.statusCode;
      final body = response.data;
      if (status == 200 || status == 206) {
        if (body == null) break;
        final prefix = BytesBuilder();
        await for (final chunk in body.stream) {
          receivedPrefix |= chunk.isNotEmpty;
          final take = min(_prefixLimit - prefix.length, chunk.length);
          prefix.add(Uint8List.sublistView(chunk, 0, take));
          if (prefix.length == _prefixLimit) break;
        }
        cancellation.cancel();
        authenticatedFile =
            receivedPrefix && _looksLikeFile(response, prefix.takeBytes());
        break;
      }
      // Cancelling only the consumer of Dio's wrapped stream can leave the
      // underlying response open. Terminate this request before the next hop.
      cancellation.cancel();
      final location = response.headers['location']?.firstOrNull;
      final redirect = location == null ? null : Uri.tryParse(location);
      if (expired ||
          status == null ||
          status < 300 ||
          status >= 400 ||
          redirect == null) {
        break;
      }
      final target = uri.resolveUri(redirect);
      if (!isLearnAssetUri(target) ||
          isLearnLoginUri(target) ||
          isIdentityLoginUri(target)) {
        break;
      }
      uri = target;
      cancellation = CancelToken();
    }
  } catch (_) {
    // Report only the observed status and booleans, including on transport errors.
  } finally {
    timer.cancel();
    cancellation.cancel();
  }
  report('courseFilePrefix', authenticatedFile ? 'ok' : 'failed', clock, {
    'httpStatus': ?status,
    'authenticatedFile': authenticatedFile,
    'receivedPrefix': receivedPrefix,
  });
}

bool _looksLikeFile(Response<ResponseBody> response, Uint8List prefix) {
  final source = utf8.decode(prefix, allowMalformed: true);
  if (looksLikeIdentityLoginPage(source) ||
      looksLikeLearnSessionExpiredPage(source)) {
    return false;
  }
  final disposition =
      response.headers['content-disposition']?.firstOrNull
          ?.toLowerCase()
          .trimLeft() ??
      '';
  if (disposition.startsWith('attachment')) return true;
  final type =
      response.headers['content-type']?.firstOrNull?.toLowerCase() ?? '';
  final snippet = source.trimLeft().toLowerCase();
  return !type.contains('text/html') &&
      !type.contains('application/json') &&
      !snippet.startsWith('<!doctype html') &&
      !snippet.startsWith('<html') &&
      !snippet.startsWith('{');
}
