import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;

import 'urls.dart' as urls;

final _learnOrigin = Uri.parse(urls.learnPrefix).origin;

/// Dio can expose a relative Location as [Response.realUri]. Resolve each hop
/// against the preceding URI so origin checks use the actual response origin.
Uri effectiveResponseUri(Response<dynamic> response) => response.redirects.fold(
  response.requestOptions.uri,
  (uri, redirect) => uri.resolveUri(redirect.location),
);

bool isIdentityLoginUri(Uri? uri) {
  if (uri == null) return false;
  return uri.host == Uri.parse(urls.idPrefix).host ||
      uri.path.contains('login_timeout') ||
      uri.queryParameters.containsKey('login_timeout') ||
      uri.path.contains('/do/off/ui/auth/login/');
}

bool isLearnLoginUri(Uri? uri) =>
    uri != null && isLearnAssetUri(uri) && uri.path == '/f/login';

bool looksLikeIdentityLoginPage(String source) {
  if (!source.trimLeft().startsWith('<')) return false;
  final page = html.parse(source);
  return page.querySelector(
            '#sm2publicKey, input[name="i_user"], input[name="i_pass"]',
          ) !=
          null ||
      page.querySelector('title')?.text.contains('统一身份认证') == true;
}

/// Recognize school login and error pages by their rendered structure.
bool looksLikeLearnSessionExpiredPage(String source) {
  if (!source.trimLeft().startsWith('<')) return false;
  final page = html.parse(source);
  final title = page.querySelector('title')?.text.trim();
  if (title == '登录超时') return true;
  if (title?.replaceAll(RegExp(r'\s+'), '') == '登录页-清华大学网络学堂' &&
      page.querySelector('script[src="/res/js/common/login.js"]') != null) {
    return true;
  }
  final panel = page.querySelector('.bground');
  if (panel == null) return false;
  if (panel.querySelector('.infoo')?.text.trim() == '您未登录或登录失效') return true;
  return panel.querySelector(r'img[src$="/log_fail.png"]') != null &&
      panel.querySelector('.chongxin')?.text.trim() == '登录网络学堂' &&
      RegExp(r'错误码为\s*[:：]\s*(401|403)\b').hasMatch(panel.text);
}

bool isLearnAssetUri(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    uri.origin == _learnOrigin;

/// Called separately on each attempt, so a retry uses the renewed CSRF token.
Uri withLearnAssetCsrf(Uri uri, String token) {
  if (!isLearnAssetUri(uri) || token.isEmpty) return uri;
  return uri.replace(
    queryParameters: {
      ...uri.queryParametersAll,
      '_csrf': [token],
    },
  );
}
