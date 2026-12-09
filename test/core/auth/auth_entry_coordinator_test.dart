import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/api/enums.dart';
import 'package:learn_y/core/api/learn_api.dart';
import 'package:learn_y/core/auth/auth_entry_coordinator.dart';
import 'package:learn_y/core/auth/auth_entry_models.dart';
import 'package:learn_y/core/auth/auth_relogin_models.dart';
import 'package:learn_y/core/auth/auth_relogin_service.dart';
import 'package:learn_y/core/auth/auto_relogin_capability_store.dart';
import 'package:learn_y/core/auth/credential_vault.dart';
import 'package:learn_y/core/auth/sso_cookie_bridge.dart';
import 'package:learn_y/core/auth/sso_fallback_page_parser.dart';
import 'package:learn_y/core/auth/sso_session_bootstrapper.dart';
import 'package:learn_y/core/database/database.dart';
import 'package:learn_y/core/providers/auth_preferences_provider.dart';

void main() {
  group('AuthEntryCoordinator', () {
    test(
      'existing enrollment retries without another login or preference toggle',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final preferences = AutoReloginPreferenceNotifier(
          db,
          initialEnabled: false,
        );
        final service = _FakeAuthReloginService(
          result: const AuthReloginResult.failure(
            stage: AuthReloginFailureStage.identityAuthentication,
            reason: FailReason.errorFetchFromId,
          ),
        );
        final store = AutoReloginCapabilityStore(
          preferenceNotifier: preferences,
          statusNotifier: AutoReloginStatusNotifier(db),
          authReloginService: service,
          invalidateStoredCredentialAvailability: () {},
        );
        var completions = 0;
        final coordinator = AuthEntryCoordinator(
          sessionBootstrapper: _FakeBootstrapper(username: 'student'),
          authReloginService: service,
          autoReloginCapabilityStore: store,
          onLoginSuccess: (_) async {
            completions++;
          },
        );
        const payload = AutoReloginEnrollmentPayload(
          username: 'account',
          password: 'password',
          fingerPrint: 'fingerprint',
        );
        final failed = await coordinator.configureAutoReloginForExistingSession(
          username: 'student',
          enrollmentPayload: payload,
        );
        expect(failed.autoReloginConfigured, isFalse);
        expect(preferences.state, isFalse);
        service.result = const AuthReloginResult.success();
        final recovered = await coordinator
            .configureAutoReloginForExistingSession(
              username: 'student',
              enrollmentPayload: payload,
            );
        expect(recovered.autoReloginConfigured, isTrue);
        expect(preferences.state, isTrue);
        expect(completions, 0);
      },
    );
    test(
      'pending login waits for campus verification and can retry failure',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final service = _FakeAuthReloginService(
          result: const AuthReloginResult.success(),
        );
        final store = AutoReloginCapabilityStore(
          preferenceNotifier: AutoReloginPreferenceNotifier(
            db,
            initialEnabled: false,
          ),
          statusNotifier: AutoReloginStatusNotifier(db),
          authReloginService: service,
          invalidateStoredCredentialAvailability: () {},
        );
        final events = <String>[];
        final coordinator = AuthEntryCoordinator(
          sessionBootstrapper: _FakeBootstrapper(username: 'student'),
          authReloginService: service,
          autoReloginCapabilityStore: store,
          onLoginSuccess: (_) async {
            events.add('published');
          },
        );
        await expectLater(
          coordinator.completePendingLogin(
            'student',
            completeCampusSession: () async {
              throw StateError('verification unavailable');
            },
          ),
          throwsStateError,
        );
        expect(events, isEmpty);
        await coordinator.completePendingLogin(
          'student',
          completeCampusSession: () async {
            events.add('campus');
          },
        );
        expect(events, ['campus', 'published']);
      },
    );
    test(
      'settings ticket configures without publishing login or campus continuation',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final service = _FakeAuthReloginService(
          result: const AuthReloginResult.success(),
        );
        final store = AutoReloginCapabilityStore(
          preferenceNotifier: AutoReloginPreferenceNotifier(
            db,
            initialEnabled: false,
          ),
          statusNotifier: AutoReloginStatusNotifier(db),
          authReloginService: service,
          invalidateStoredCredentialAvailability: () {},
        );
        var completions = 0;
        var campusPreparations = 0;
        final coordinator = AuthEntryCoordinator(
          sessionBootstrapper: _FakeBootstrapper(username: 'student'),
          authReloginService: service,
          autoReloginCapabilityStore: store,
          onLoginSuccess: (_) async {
            completions++;
          },
        );
        final result = await coordinator.consumeRoamingCallback(
          request: const AuthEntryRequest.enableAutoRelogin(
            input: AutoReloginSetupInput(
              username: 'account',
              password: 'password',
            ),
          ),
          callback: _roamingCallback,
          enrollmentPayload: const AutoReloginEnrollmentPayload(
            username: 'account',
            password: 'password',
            fingerPrint: 'fingerprint',
          ),
          completeCampusSession: () async {
            campusPreparations++;
          },
        );
        expect(result.autoReloginConfigured, isTrue);
        expect(completions, 0);
        expect(campusPreparations, 0);
      },
    );
    test(
      'SSO shortcut keeps enrollment alive until the pending login is complete',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final preferences = AutoReloginPreferenceNotifier(
          db,
          initialEnabled: false,
        );
        final status = AutoReloginStatusNotifier(db);
        final service = _FakeAuthReloginService(
          result: const AuthReloginResult.success(),
        );
        final store = AutoReloginCapabilityStore(
          preferenceNotifier: preferences,
          statusNotifier: status,
          authReloginService: service,
          invalidateStoredCredentialAvailability: () {},
        );
        var completions = 0;
        final completionEvents = <String>[];
        final bootstrapper = _FakeBootstrapper(username: 'student');
        final coordinator = AuthEntryCoordinator(
          sessionBootstrapper: bootstrapper,
          authReloginService: service,
          autoReloginCapabilityStore: store,
          onLoginSuccess: (_) async {
            completions++;
            completionEvents.add('login');
          },
        );
        await coordinator.consumeRoamingCallback(
          request: const AuthEntryRequest.loginOnly(),
          callback: _roamingCallback,
          deferLoginCompletion: true,
        );
        expect(bootstrapper.roamingCallback, _roamingCallback);
        expect(completions, 0);
        final result = await coordinator.configureAutoReloginForExistingSession(
          username: 'student',
          completePendingLogin: true,
          completeCampusSession: () async {
            completionEvents.add('campus');
          },
          enrollmentPayload: const AutoReloginEnrollmentPayload(
            username: 'account',
            password: 'password',
            fingerPrint: 'fingerprint',
          ),
        );
        // No SMS/trusted token is required when a real credential probe succeeds.
        expect(result.autoReloginConfigured, isTrue);
        expect(completions, 1);
        expect(completionEvents, ['campus', 'login']);
        expect(preferences.state, isTrue);
      },
    );
    test(
      'successful enrollment marks capability ready and enables preference',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);

        final preferenceNotifier = AutoReloginPreferenceNotifier(
          db,
          initialEnabled: false,
        );
        final statusNotifier = AutoReloginStatusNotifier(db);
        final authReloginService = _FakeAuthReloginService(
          result: const AuthReloginResult.success(),
        );
        final capabilityStore = AutoReloginCapabilityStore(
          preferenceNotifier: preferenceNotifier,
          statusNotifier: statusNotifier,
          authReloginService: authReloginService,
          invalidateStoredCredentialAvailability: () {},
        );

        String? loggedInUser;
        final coordinator = AuthEntryCoordinator(
          sessionBootstrapper: _FakeBootstrapper(username: '静昱鸣'),
          authReloginService: authReloginService,
          autoReloginCapabilityStore: capabilityStore,
          onLoginSuccess: (username) async {
            loggedInUser = username;
          },
        );

        final result = await coordinator.consumeRoamingCallback(
          request: AuthEntryRequest.loginAndEnableAutoRelogin(
            input: const AutoReloginSetupInput(
              username: '2024000000',
              password: 'secret',
            ),
          ),
          callback: _roamingCallback,
          enrollmentPayload: const AutoReloginEnrollmentPayload(
            username: '2024000000',
            password: 'secret',
            fingerPrint: 'fp',
            fingerGenPrint: 'trusted-token',
            singleLoginEnabled: true,
          ),
        );

        expect(loggedInUser, '静昱鸣');
        expect(result.autoReloginConfigured, isTrue);
        expect(preferenceNotifier.state, isTrue);
        expect(statusNotifier.state.phase, AutoReloginStatusPhase.ready);
        expect(statusNotifier.state.lastProbeAt, isNotNull);
        expect(authReloginService.capturedFingerGenPrint, 'trusted-token');
        expect(authReloginService.capturedFingerGenPrint3, 'trusted-token');
        expect(authReloginService.capturedSingleLoginEnabled, isTrue);
      },
    );

    test('login still succeeds when enrollment probe fails', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final preferenceNotifier = AutoReloginPreferenceNotifier(
        db,
        initialEnabled: false,
      );
      final statusNotifier = AutoReloginStatusNotifier(db);
      final authReloginService = _FakeAuthReloginService(
        result: const AuthReloginResult.failure(
          stage: AuthReloginFailureStage.identityAuthentication,
          reason: FailReason.badCredential,
        ),
      );
      final capabilityStore = AutoReloginCapabilityStore(
        preferenceNotifier: preferenceNotifier,
        statusNotifier: statusNotifier,
        authReloginService: authReloginService,
        invalidateStoredCredentialAvailability: () {},
      );

      String? loggedInUser;
      final coordinator = AuthEntryCoordinator(
        sessionBootstrapper: _FakeBootstrapper(username: '静昱鸣'),
        authReloginService: authReloginService,
        autoReloginCapabilityStore: capabilityStore,
        onLoginSuccess: (username) async {
          loggedInUser = username;
        },
      );

      final result = await coordinator.consumeRoamingCallback(
        request: AuthEntryRequest.loginAndEnableAutoRelogin(
          input: const AutoReloginSetupInput(
            username: '2024000000',
            password: 'secret',
          ),
        ),
        callback: _roamingCallback,
        enrollmentPayload: const AutoReloginEnrollmentPayload(
          username: '2024000000',
          password: 'secret',
          fingerPrint: 'fp',
          fingerGenPrint: 'trusted-token',
        ),
      );

      expect(loggedInUser, '静昱鸣');
      expect(result.autoReloginConfigured, isFalse);
      expect(result.noticeMessage, contains('密码不正确'));
      expect(preferenceNotifier.state, isFalse);
      expect(statusNotifier.state.phase, AutoReloginStatusPhase.degraded);
    });

    test(
      'configureAutoReloginForExistingSession upgrades existing session without relogin callback',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);

        final preferenceNotifier = AutoReloginPreferenceNotifier(
          db,
          initialEnabled: false,
        );
        final statusNotifier = AutoReloginStatusNotifier(db);
        final authReloginService = _FakeAuthReloginService(
          result: const AuthReloginResult.success(),
        );
        final capabilityStore = AutoReloginCapabilityStore(
          preferenceNotifier: preferenceNotifier,
          statusNotifier: statusNotifier,
          authReloginService: authReloginService,
          invalidateStoredCredentialAvailability: () {},
        );

        String? loggedInUser;
        final coordinator = AuthEntryCoordinator(
          sessionBootstrapper: _FakeBootstrapper(username: '静昱鸣'),
          authReloginService: authReloginService,
          autoReloginCapabilityStore: capabilityStore,
          onLoginSuccess: (username) async {
            loggedInUser = username;
          },
        );

        final result = await coordinator.configureAutoReloginForExistingSession(
          username: '静昱鸣',
          enrollmentPayload: const AutoReloginEnrollmentPayload(
            username: '2024000000',
            password: 'secret',
            fingerPrint: 'fp',
            fingerGenPrint: 'trusted-token',
            singleLoginEnabled: true,
          ),
        );

        expect(result.username, '静昱鸣');
        expect(result.autoReloginConfigured, isTrue);
        expect(loggedInUser, isNull);
        expect(preferenceNotifier.state, isTrue);
        expect(statusNotifier.state.phase, AutoReloginStatusPhase.ready);
        expect(authReloginService.capturedFingerGenPrint3, 'trusted-token');
      },
    );
  });
}

final _roamingCallback = Uri.parse(
  'https://learn.tsinghua.edu.cn/f/j_spring_security_thauth_roaming_entry?'
  'ticket=ST-1&service=%2Fcourses',
);

class _FakeBootstrapper extends SsoSessionBootstrapper {
  _FakeBootstrapper({required this.username})
    : super(Learn2018Helper(), SsoCookieBridge(Learn2018Helper()));

  final String username;

  @override
  Future<String> establishSessionFromRoamingCallback(Uri callback) async {
    roamingCallback = callback;
    return username;
  }

  Uri? roamingCallback;

  @override
  Future<String> establishFallbackSession({
    required SsoFallbackPageSnapshot pageSnapshot,
    required String cookieString,
  }) async {
    return username;
  }
}

class _FakeAuthReloginService extends AuthReloginService {
  _FakeAuthReloginService({required this.result})
    : super(CredentialVault(const _NoopSecureStorage()));

  AuthReloginResult result;
  String? capturedFingerGenPrint;
  String? capturedFingerGenPrint3;
  bool? capturedSingleLoginEnabled;

  @override
  Future<AuthReloginResult> saveEnrolledCredential({
    required String username,
    required String password,
    required String fingerPrint,
    String fingerGenPrint = '',
    String fingerGenPrint3 = '',
    String deviceName = '',
    bool singleLoginEnabled = false,
  }) async {
    capturedFingerGenPrint = fingerGenPrint;
    capturedFingerGenPrint3 = fingerGenPrint3;
    capturedSingleLoginEnabled = singleLoginEnabled;
    return result;
  }

  @override
  Future<void> clearStoredCredential() async {}
}

class _NoopSecureStorage implements FlutterSecureStorage {
  const _NoopSecureStorage();

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
