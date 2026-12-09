import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/api/learn_api.dart';
import 'package:learn_y/core/api/urls.dart' as urls;
import 'package:learn_y/core/auth/auth_entry_coordinator.dart';
import 'package:learn_y/core/auth/auth_entry_models.dart';
import 'package:learn_y/core/providers/api_client_provider.dart';
import 'package:learn_y/features/auth/widgets/identity_auth_flow_screen.dart';
import 'package:learn_y/features/auth/widgets/identity_auth_web_surface.dart';

void main() {
  testWidgets('changing the official form account allows only ordinary login', (
    tester,
  ) async {
    final api = Learn2018Helper();
    addTearDown(() => api.dio.close());
    final coordinator = _Coordinator();
    final webSurface = _Surface();
    late IdentityAuthWebCallbacks callbacks;
    AuthEntryResult? outcome;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(api),
          authEntryCoordinatorProvider.overrideWithValue(coordinator),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  outcome = await Navigator.of(context).push<AuthEntryResult>(
                    MaterialPageRoute(
                      builder: (_) => IdentityAuthFlowScreen(
                        request:
                            const AuthEntryRequest.loginAndEnableAutoRelogin(
                              input: AutoReloginSetupInput(
                                username: 'entered-account',
                                password: 'synthetic-password',
                              ),
                            ),
                        webSurfaceFactory: (value) {
                          callbacks = value;
                          return webSurface;
                        },
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await callbacks.onPageFinished(urls.idLogin());
    expect(
      webSurface.script,
      contains("send('loginForm', {accountMatchesInput: false})"),
    );
    callbacks.onJavaScriptMessage({
      'type': 'loginForm',
      'data': {'accountMatchesInput': false},
    });
    // An additional challenge can submit without an account field.
    callbacks.onJavaScriptMessage({
      'type': 'loginForm',
      'data': {'fingerPrint': 'synthetic-fingerprint'},
    });
    expect(
      callbacks.onNavigationRequest(
        urls.learnAuthRoam('synthetic-ticket'),
        canPreventNavigation: true,
      ),
      isTrue,
    );
    await tester.pumpAndSettle();

    expect(coordinator.requests, [AuthEntryMode.loginOnly]);
    expect(coordinator.completedUsername, isNull);
    expect(webSurface.addresses, [urls.idLogin()]);
    expect(find.textContaining('请在 LearnY 重新输入同一账号'), findsOneWidget);
    expect(find.text('重试校验'), findsNothing);

    await tester.tap(find.text('先完成登录'));
    await tester.pumpAndSettle();
    expect(coordinator.completedUsername, 'verified display name');
    expect(outcome?.autoReloginConfigured, isFalse);
    expect(outcome?.noticeMessage, contains('重新输入同一账号'));
  });
}

class _Coordinator implements AuthEntryCoordinator {
  final requests = <AuthEntryMode>[];
  String? completedUsername;

  @override
  Future<AuthEntryResult> consumeRoamingCallback({
    required AuthEntryRequest request,
    required Uri callback,
    AutoReloginEnrollmentPayload? enrollmentPayload,
    Future<void> Function()? completeCampusSession,
    bool deferLoginCompletion = false,
  }) async {
    requests.add(request.mode);
    expectSync(enrollmentPayload, isNull);
    expectSync(deferLoginCompletion, isTrue);
    return const AuthEntryResult(username: 'verified display name');
  }

  @override
  Future<void> completePendingLogin(
    String username, {
    Future<void> Function()? completeCampusSession,
  }) async {
    completedUsername = username;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Surface implements IdentityAuthWebSurfaceController {
  final addresses = <String>[];
  String? script;

  @override
  Future<IdentityAuthWebAvailability> initialize() async =>
      const IdentityAuthWebAvailability.available();

  @override
  Widget buildView() => const SizedBox.shrink();

  @override
  Future<void> loadUrl(String address) async => addresses.add(address);

  @override
  Future<void> runJavaScript(String value) async => script = value;

  @override
  Future<String?> getCookieHeaderForUrl(String url) async => 'session=fixture';

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
