import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/api/enums.dart';
import 'package:learn_y/core/api/learn_api.dart';
import 'package:learn_y/core/api/models.dart';
import 'package:learn_y/core/api/urls.dart' as urls;
import 'package:learn_y/core/auth/auth_relogin_service.dart';
import 'package:learn_y/core/auth/credential_vault.dart';

import 'live_school_credential_prompt.dart';
import 'live_school_reads.dart';

void main() {
  test(
    'live read-only LearnY check',
    _runLiveCheck,
    skip: Platform.isWindows && Platform.environment['LEARNY_LIVE_CHECK'] == '1'
        ? false
        : 'Explicit opt-in on Windows required.',
    timeout: const Timeout(Duration(minutes: 15)),
  );
}

Future<void> _runLiveCheck() async {
  final originalDebugPrint = debugPrint;
  debugPrint = (_, {wrapWidth}) {};
  final clock = Stopwatch()..start();
  final vault = _TemporaryCredentialVault();
  final helper = Learn2018Helper(
    config: HelperConfig(
      cookieJar: CookieJar(),
      campusCredentialProvider: vault.campusCredential,
    ),
  );
  var sawDoubleAuthRedirect = false;
  helper.dio.interceptors.add(
    InterceptorsWrapper(
      onResponse: (response, handler) {
        sawDoubleAuthRedirect |= isDoubleAuthRedirect(
          response.requestOptions.uri,
          response.headers['location']?.firstOrNull,
        );
        handler.next(response);
      },
    ),
  );

  try {
    vault.credential = _promptForCredential();
    if (vault.credential == null) {
      _report('login', 'cancelled', clock);
      return;
    }
    clock.reset();
    final authentication = await AuthReloginService(vault).tryRelogin(helper);
    if (!authentication.succeeded) {
      _report(
        'login',
        sawDoubleAuthRedirect ||
                authentication.reason == FailReason.identityVerificationRequired
            ? 'manualVerificationRequired'
            : 'failed',
        clock,
        {
          'failureStage': authentication.failureStage?.name,
          'reason': authentication.reason?.name,
          if (!sawDoubleAuthRedirect &&
              authentication.reason == FailReason.invalidResponse &&
              authentication.details?.startsWith('identityStatus=') == true)
            'manualVerificationMayBeRequired': true,
        },
      );
      return;
    }
    _report('login', 'sessionEstablished', clock);

    sawDoubleAuthRedirect = false;
    await runSchoolReadChecks(
      helper,
      clock,
      _report,
      sawIdentityRedirect: () => sawDoubleAuthRedirect,
    );
  } on WindowsCredentialPromptException catch (error) {
    _report('credentialPrompt', 'failed', clock, {
      'systemStatus': error.status,
    });
  } catch (_) {
    _report('runner', 'failed', clock);
  } finally {
    await vault.clear();
    helper.dio.close(force: true);
    await helper.cookieJar.deleteAll();
    debugPrint = originalDebugPrint;
  }
}

StoredCredential? _promptForCredential() {
  final input = promptSchoolCredential();
  if (input == null) return null;
  if (input.username.isEmpty || input.password.isEmpty) {
    throw StateError('Account and password are required');
  }
  final random = Random.secure();
  return StoredCredential(
    username: input.username,
    password: input.password,
    fingerPrint: List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join(),
  );
}

/// Supplies only this run's temporary input to the production auth flows.
final class _TemporaryCredentialVault implements CredentialVault {
  StoredCredential? credential;

  @override
  Future<StoredCredential?> read() async => credential;

  @override
  Future<bool> hasCredential() async => credential != null;

  @override
  Future<void> save(StoredCredential credential) async {
    throw UnsupportedError('The diagnostic can only read its temporary input');
  }

  @override
  Future<void> clear() async => credential = null;

  Future<Credential> campusCredential() async {
    final current = credential;
    if (current == null) throw const ApiError(reason: FailReason.noCredential);
    return Credential(
      username: current.username,
      password: current.password,
      fingerPrint: current.fingerPrint,
    );
  }
}

bool isDoubleAuthRedirect(Uri source, String? location) {
  final identityCheck = Uri.parse(urls.idLoginCheck());
  bool isIdentityHost(Uri uri) =>
      uri.scheme == identityCheck.scheme &&
      uri.host == identityCheck.host &&
      uri.port == identityCheck.port &&
      uri.userInfo.isEmpty;

  if (!isIdentityHost(source) ||
      source.path != identityCheck.path ||
      location == null) {
    return false;
  }
  final target = Uri.tryParse(location);
  if (target == null) return false;
  final resolved = source.resolveUri(target);
  return isIdentityHost(resolved) && resolved.path.startsWith('/b/doubleAuth/');
}

void _report(
  String stage,
  String status,
  Stopwatch clock, [
  Map<String, Object?>? values,
]) => _emit({
  'stage': stage,
  'status': status,
  'elapsedMs': clock.elapsedMilliseconds,
  ...?values,
});

void _emit(Map<String, Object?> values) =>
    debugPrintSynchronously(jsonEncode(values));
