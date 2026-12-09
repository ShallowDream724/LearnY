import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/auth/sso_fallback_page_parser.dart';
import 'package:learn_y/core/auth/sso_ticket_parser.dart';

void main() {
  group('SsoTicketParser', () {
    const parser = SsoTicketParser();

    test('preserves the callback path and original query', () {
      for (final branch in ['f', 'b']) {
        final callback =
            '$_learn/$branch/$_roamingEndpoint?'
            'lang=zh&ticket=ST-12345&service=%2Fcourses&lang=en';
        final instruction = parser.inspectNavigation(callback);

        expect(instruction.shouldConsumeTicket, isTrue);
        expect(instruction.roamingCallback.toString(), callback);
      }
    });

    test('allows unrelated, untrusted and malformed callback navigations', () {
      for (final url in [
        'https://id.tsinghua.edu.cn/cas/login/form',
        'https://id.tsinghua.edu.cn/f/$_roamingEndpoint?ticket=ST-12345',
        'https://learn.tsinghua.edu.cn.example.org/f/$_roamingEndpoint?ticket=ST-12345',
        'https://learn.tsinghua.edu.cn:8443/f/$_roamingEndpoint?ticket=ST-12345',
        'http://learn.tsinghua.edu.cn/f/$_roamingEndpoint?ticket=ST-12345',
        '$_learn/x/$_roamingEndpoint?ticket=ST-12345',
        '$_learn/f/another-auth?next=../$_roamingEndpoint&ticket=ST-12345',
        '$_learn/f/$_roamingEndpoint',
        '$_learn/f/$_roamingEndpoint?ticket=',
        '$_learn/f/$_roamingEndpoint?ticket=ST-1&ticket=ST-2',
      ]) {
        expect(
          parser.inspectNavigation(url).shouldBlockNavigation,
          isFalse,
          reason: url,
        );
      }
    });

    test('starts the fallback only on eligible Learn pages', () {
      expect(parser.shouldAttemptFallback(_coursePage.toString()), isTrue);
      expect(
        parser.shouldAttemptFallback('$_learn/f/wlxt/index/course/teacher'),
        isTrue,
      );
      for (final url in [
        '$_learn/',
        '$_learn/f/login',
        '$_learn/f/redirectByStuOrTeacher',
        '$_learn/f/$_roamingEndpoint?ticket=ST-12345',
        '$_learn/f/wlxt/index/course/student/?login_timeout=1',
        '$_learn/f/wlxt/index/course/student/unknown',
        'https://learn.tsinghua.edu.cn.example.org${_coursePage.path}',
        'https://learn.tsinghua.edu.cn:8443${_coursePage.path}',
        'http://learn.tsinghua.edu.cn${_coursePage.path}',
      ]) {
        expect(parser.shouldAttemptFallback(url), isFalse, reason: url);
      }
    });

    test('hands off a ticket once only when navigation can be prevented', () {
      final navigation = SsoRoamingNavigation(parser);
      final callback = '$_learn/f/$_roamingEndpoint?ticket=ST-12345';
      final alreadyNavigating = navigation.inspectNavigation(
        callback,
        canPreventNavigation: false,
        canConsumeTicket: true,
      );
      expect(alreadyNavigating.shouldBlockNavigation, isFalse);
      expect(alreadyNavigating.roamingCallback, isNull);

      final first = navigation.inspectNavigation(
        callback,
        canPreventNavigation: true,
        canConsumeTicket: true,
      );
      expect(first.shouldBlockNavigation, isTrue);
      expect(first.roamingCallback, Uri.parse(callback));

      final repeated = navigation.inspectNavigation(
        '$_learn/b/$_roamingEndpoint?lang=zh&ticket=ST-12345',
        canPreventNavigation: true,
        canConsumeTicket: true,
      );
      expect(repeated.shouldBlockNavigation, isTrue);
      expect(repeated.roamingCallback, isNull);
    });
  });

  group('SsoFallbackPageParser', () {
    const parser = SsoFallbackPageParser();

    test('extracts csrf token and username from WebView html snapshot', () {
      final snapshot = parser.parse(
        '"<html><body><a class=\\"user-log\\">demo</a>'
        '<input type=\\"hidden\\" name=\\"_csrf\\" value=\\"csrf-123\\" />'
        '</body></html>"',
        pageUri: _coursePage,
      );

      expect(snapshot.csrfToken, 'csrf-123');
      expect(snapshot.username, 'demo');
    });

    test('throws when csrf token is missing', () {
      expect(
        () => parser.parse(
          '"<html><body>missing csrf</body></html>"',
          pageUri: _coursePage,
        ),
        throwsA(isA<SsoFallbackParseException>()),
      );
    });

    test('rejects expired or off-origin pages even with a csrf field', () {
      const csrfField = '<input name="_csrf" value="csrf-123">';
      for (final (pageUri, source) in [
        (Uri.parse('$_learn/f/login'), '<html>$csrfField</html>'),
        (Uri.parse('https://example.org/'), '<html>$csrfField</html>'),
        (
          _coursePage,
          '<html><title>登录页 -清华大学网络学堂</title>'
              '<script src="/res/js/common/login.js"></script>$csrfField</html>',
        ),
      ]) {
        expect(
          () => parser.parse(source, pageUri: pageUri),
          throwsA(isA<SsoFallbackParseException>()),
        );
      }
    });
  });
}

const _learn = 'https://learn.tsinghua.edu.cn';
const _roamingEndpoint = 'j_spring_security_thauth_roaming_entry';
final _coursePage = Uri.parse('$_learn/f/wlxt/index/course/student/');
