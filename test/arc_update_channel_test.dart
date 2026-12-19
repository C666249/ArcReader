import 'package:flutter_test/flutter_test.dart';
import 'package:wenku8_flutter/updates/app_updates.dart';

void main() {
  const repo = 'C666249/ArcReader';
  Map<String, dynamic> release({String tag = 'v2.2.19+30',
      String name = 'ArcReader-V2.2.19-Stable-arm64.apk',
      bool prerelease = false, bool digest = true, String? body}) => {
    'tag_name': tag, 'draft': false, 'prerelease': prerelease, if (body != null) 'body': body,
    'assets': [{
      'name': name, 'size': 1234,
      'browser_download_url': 'https://github.com/$repo/releases/download/$tag/$name',
      if (digest) 'digest': 'sha256:${List.filled(64, 'a').join()}',
    }],
  };
  test('only valid stable ArcReader releases accepted', () {
    final result = AppRelease.fromGithub(release(), repo)!;
    expect(result.assetFor(['arm64-v8a']), isNotNull);
    expect(result.isNewerThan(const InstalledApp(
      version: '2.2.18', build: 29, abis: ['arm64-v8a'])), isTrue);
    expect(result.isNewerThan(const InstalledApp(
      version: '2.2.18', build: 31, abis: ['arm64-v8a'])), isFalse);
    expect(AppRelease.fromGithub(release(prerelease: true), repo), isNull);
    expect(AppRelease.fromGithub(release(digest: false), repo), isNull);
    expect(AppRelease.fromGithub(release(tag: 'v2.2.19'), repo), isNull);
    expect(AppRelease.fromGithub(release(tag: 'v2.2.19', body: 'ArcReader-VersionCode: 30\r\n'), repo)?.version.build, 30);
    expect(AppRelease.fromGithub(release(tag: 'v2.2.19', body: 'ArcReader-VersionCode: 30\nArcReader-VersionCode: 31'), repo), isNull);
    expect(AppRelease.fromGithub(release(name: 'ArcReader-unsigned.apk'), repo), isNull);
  });
}
