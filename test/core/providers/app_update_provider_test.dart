import 'package:flutter_test/flutter_test.dart';
import 'package:learn_y/core/providers/app_update_provider.dart';

void main() {
  AppUpdateInfo check(
    String tag, {
    String version = '0.1.7',
    String build = '46',
    String? title,
    String? notes,
  }) => AppUpdateInfo.fromRelease(
    currentBuild: AppBuildInfo(
      version: version,
      buildNumber: build,
      packageName: 'com.learny.learn_y',
    ),
    tag: tag,
    releaseUrl: '$appRepositoryUrl/releases/tag/$tag',
    title: title,
    notes: notes,
  );

  test(
    'newer builds of the same release use numeric order and show both numbers',
    () {
      final result = check('v0.1.7+100', build: '99');
      expect(result.hasUpdate, isTrue);
      expect(result.statusLabel, '发现 0.1.7 (100)');
      expect(result.releaseUrl, endsWith('v0.1.7+100'));
      expect(check('v0.1.7+46').hasUpdate, isFalse);
      expect(check('v0.1.7+45').hasUpdate, isFalse);
      expect(check('v0.1.7+48', build: '').hasUpdate, isFalse);
      expect(
        check('v0.1.7+48', version: '0.1.7+46', build: '').hasUpdate,
        isTrue,
      );
    },
  );

  test('version and prerelease ordering take priority over the build', () {
    expect(check('v0.1.8+1').hasUpdate, isTrue);
    expect(check('v0.1.6+999').hasUpdate, isFalse);
    expect(check('v0.1.7-beta+50').hasUpdate, isFalse);
    expect(check('v0.1.7', version: '0.1.7-beta').hasUpdate, isTrue);
    expect(check('v0.1.7', version: '0.1.5', build: '45').hasUpdate, isTrue);
    expect(check('bad-tag').hasUpdate, isFalse);
  });

  test('plain tags use the release title or historical dated header', () {
    const notes =
        '# LearnY 0.1.7\r\n\r\n2026-12-17 · build 47 · Windows x64 / Android\r\n';
    expect(check('v0.1.7', notes: notes).hasUpdate, isTrue);
    expect(check('v0.1.7', title: 'LearnY 0.1.7 (build 47)').hasUpdate, isTrue);
    expect(
      check(
        'v0.1.7+46',
        title: 'LearnY 0.1.7 (build 47)',
        notes: notes,
      ).hasUpdate,
      isFalse,
    );
    expect(check('v0.1.7', notes: '升级说明\n- 曾经测试 build 99').hasUpdate, isFalse);
    expect(check('v0.1.7').hasUpdate, isFalse);
  });
}
