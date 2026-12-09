import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/auth/sso_ticket_parser.dart';
import 'package:learn_y/features/auth/widgets/identity_auth_web_surface.dart';
import 'package:learn_y/features/auth/widgets/identity_auth_web_surface_windows.dart';
import 'package:webview_windows/webview_windows.dart';

const _courseUrl = 'https://learn.tsinghua.edu.cn/f/wlxt/index/course/student/';
const _callbackUrl =
    'https://learn.tsinghua.edu.cn/f/j_spring_security_thauth_roaming_entry';

void main() {
  testWidgets(
    'completion uses the ready document before SourceChanged arrives',
    (tester) async {
      final browser = _Browser();
      final handoffs = <String>[];
      final surface = await _openSurface(browser, handoffs);
      addTearDown(surface.dispose);

      browser.showDocument(_callbackUrl, 1);
      browser.sources.add('$_callbackUrl?ticket=synthetic');
      await _deliverEvents(tester);
      expect(handoffs, isEmpty);

      browser.showDocument(_courseUrl, 2);
      browser.loading.add(LoadingState.navigationCompleted);
      await _deliverEvents(tester);
      expect(handoffs, [_courseUrl]);

      browser.sources.add(_courseUrl);
      browser.loading.add(LoadingState.navigationCompleted);
      browser.sources.add(_courseUrl);
      await _deliverEvents(tester);
      expect(handoffs, [_courseUrl]);
    },
  );

  testWidgets(
    'SourceChanged retries an old ready document and handles SPA landings',
    (tester) async {
      final browser = _Browser();
      final handoffs = <String>[];
      final surface = await _openSurface(browser, handoffs);
      addTearDown(surface.dispose);

      browser.sources.add(_callbackUrl);
      browser.showDocument(_callbackUrl, 1);
      await _deliverEvents(tester);
      expect(handoffs, isEmpty);

      // The source can change without a new document or a completion event.
      final courseWithoutTrailingSlash = _courseUrl.substring(
        0,
        _courseUrl.length - 1,
      );
      browser.sources.add(courseWithoutTrailingSlash);
      await _deliverEvents(tester);
      expect(handoffs, isEmpty);

      browser.showDocument(courseWithoutTrailingSlash, 1);
      await tester.pump(const Duration(milliseconds: 50));
      expect(handoffs, [courseWithoutTrailingSlash]);

      browser.loading.add(LoadingState.navigationCompleted);
      await _deliverEvents(tester);
      expect(handoffs, [courseWithoutTrailingSlash]);
    },
  );

  testWidgets('stops probing when the document never becomes readable', (
    tester,
  ) async {
    final browser = _Browser();
    final handoffs = <String>[];
    final surface = await _openSurface(browser, handoffs);
    addTearDown(surface.dispose);

    browser.sources.add(_courseUrl);
    await _deliverEvents(tester);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(seconds: 5));
    expect(browser.documentReads, 3);
    expect(handoffs, isEmpty);

    browser.showDocument(_courseUrl, 1);
    browser.loading.add(LoadingState.navigationCompleted);
    await _deliverEvents(tester);
    expect(handoffs, [_courseUrl]);
  });

  testWidgets(
    'a DOM signal hands off while optional page resources still load',
    (tester) async {
      final browser = _Browser();
      final handoffs = <String>[];
      final diagnostics = <Map<String, Object>>[];
      final surface = await _openSurface(
        browser,
        handoffs,
        diagnostics: diagnostics,
      );
      addTearDown(surface.dispose);

      browser.sources.add('$_courseUrl?service=synthetic-private-value');
      browser.showDocument(_courseUrl, 1, readiness: 'loading');
      await _deliverEvents(tester);
      expect(handoffs, isEmpty);

      browser.showDocument(_courseUrl, 1, readiness: 'interactive');
      browser.messages.add('learny.identityAuth.learnReady');
      browser.messages.add('learny.identityAuth.learnReady');
      await _deliverEvents(tester);
      expect(handoffs, [_courseUrl]);
      expect(diagnostics, contains(containsPair('stage', 'domReadySignal')));
      expect(diagnostics, contains(containsPair('readyState', 'interactive')));
      expect(
        diagnostics.toString(),
        isNot(contains('synthetic-private-value')),
      );
      expect(diagnostics.toString(), isNot(contains('https://')));
    },
  );

  testWidgets('only eligible Learn shell observations report a course target', (
    tester,
  ) async {
    final browser = _Browser();
    final handoffs = <String>[];
    final shells = <String>[];
    final surface = await _openSurface(browser, handoffs, shells: shells);
    addTearDown(surface.dispose);

    const learnShell = 'https://learn.tsinghua.edu.cn/f/portal';
    for (final (url, frame, logout, home, passwordForm) in [
      (learnShell, false, true, false, false),
      (learnShell, false, false, true, true),
      ('https://learn.tsinghua.edu.cn/f/login', true, true, true, false),
      ('https://example.test/f/portal', true, true, true, false),
    ]) {
      browser.showDocument(
        url,
        1,
        frame: frame,
        logout: logout,
        home: home,
        passwordForm: passwordForm,
      );
      browser.sources.add(url);
      await _deliverEvents(tester);
      expect(shells, isEmpty);
    }

    browser.showDocument(learnShell, 2, home: true);
    browser.sources.add(learnShell);
    await _deliverEvents(tester);
    expect(shells, [learnShell]);
    expect(handoffs, isEmpty);

    browser.loading.add(LoadingState.navigationCompleted);
    await _deliverEvents(tester);
    expect(shells, [learnShell]);
  });
}

Future<void> _deliverEvents(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(Duration.zero);
}

Future<WindowsIdentityAuthWebSurfaceController> _openSurface(
  _Browser browser,
  List<String> handoffs, {
  List<String>? shells,
  List<Map<String, Object>>? diagnostics,
}) async {
  const parser = SsoTicketParser();
  final surface = WindowsIdentityAuthWebSurfaceController(
    IdentityAuthWebCallbacks(
      onPageStarted: (_) {},
      onPageFinished: (url) async {
        if (parser.shouldAttemptFallback(url)) handoffs.add(url);
      },
      onNavigationRequest: (_, {required canPreventNavigation}) {
        expectSync(canPreventNavigation, isFalse);
        return false;
      },
      onJavaScriptMessage: (_) {},
      onLearnShellReady: (url) async => shells?.add(url),
      onNavigationDiagnostic: diagnostics?.add,
    ),
    initializeEnvironment: () async =>
        const IdentityAuthWebAvailability.available(),
    createController: () => browser,
  );
  expect((await surface.initialize()).isAvailable, isTrue);
  return surface;
}

class _Browser implements WebviewController {
  final sources = StreamController<String>();
  final loading = StreamController<LoadingState>.broadcast();
  final messages = StreamController<dynamic>();
  List<Object>? document;
  int documentReads = 0;

  void showDocument(
    String url,
    num id, {
    String readiness = 'complete',
    bool frame = false,
    bool logout = false,
    bool home = false,
    bool passwordForm = false,
  }) {
    document = [url, id, readiness, frame, logout, home, passwordForm];
  }

  @override
  Stream<String> get url => sources.stream;

  @override
  Stream<LoadingState> get loadingState => loading.stream;

  @override
  Stream<dynamic> get webMessage => messages.stream;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> setPopupWindowPolicy(
    WebviewPopupWindowPolicy popupPolicy,
  ) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<ScriptID?> addScriptToExecuteOnDocumentCreated(String script) async {
    expectSync(script, contains('DOMContentLoaded'));
    expectSync(script, contains('window.top'));
    expectSync(script, isNot(contains('document.cookie')));
    return 'learnWatch';
  }

  @override
  Future<Object?> executeScript(String script) async {
    expectSync(script, contains('document.location'));
    expectSync(script, isNot(contains('document.cookie')));
    expectSync(script, isNot(contains('outerHTML')));
    documentReads++;
    return document;
  }

  @override
  Future<void> dispose() async {
    await sources.close();
    await loading.close();
    await messages.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
