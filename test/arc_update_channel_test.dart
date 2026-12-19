import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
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
  test('real HTTPS release lookup, redirect, download and digest check', () async {
    final tmp = await Directory.systemTemp.createTemp('arc-update-https-');
    addTearDown(() => tmp.delete(recursive: true));
    final cert = '${tmp.path}/cert.pem';
    final key = '${tmp.path}/key.pem';
    final generate = await Process.run('openssl', [
      'req', '-new', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
      '-subj', '/CN=localhost',
      '-addext', 'subjectAltName=DNS:localhost',
      '-out', cert, '-keyout', key,
    ]);
    expect(generate.exitCode, 0, reason: 'Create ephemeral local TLS fixture');
    final serverContext = SecurityContext()
      ..useCertificateChain(cert)
      ..usePrivateKey(key);
    final clientContext = SecurityContext()..setTrustedCertificates(cert);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4, 0, serverContext,
    );
    addTearDown(() => server.close(force: true));
    var payload = List.generate(200000, (i) => i % 251);
    final metadata = release(tag: 'v2.2.19', body: 'ArcReader-VersionCode: 30');
    final asset = (metadata['assets'] as List).single as Map;
    asset['id'] = 30;
    asset['size'] = payload.length;
    asset['digest'] = 'sha256:${sha256.convert(payload)}';
    final observed = <String>[];
    var tamper = false;
    var ranges = false;
    var rejectRanges = false;
    final served = <String>[];
    var activeRanges = 0;
    var peakRanges = 0;
    server.listen((request) async {
      final path = request.uri.path;
      observed.add(path);
      final response = request.response;
      if (path == '/repos/$repo/releases/latest' ||
          path == '/repos/$repo/releases/tags/v2.2.19') {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(metadata));
      } else if (path.startsWith('/$repo/releases/download/v2.2.19/')) {
        response.statusCode = 302;
        response.headers.set(HttpHeaders.locationHeader,
          'https://release-assets.githubusercontent.com/fixture.apk');
      } else if (path == '/fixture.apk') {
        if (ranges) {
          response.headers.set('accept-ranges', 'bytes');
          response.headers.set(HttpHeaders.etagHeader, '"arc-fixture-30"');
        }
        final range = request.headers.value(HttpHeaders.rangeHeader);
        if (request.method == 'HEAD') {
          response.contentLength = payload.length;
          await response.close();
          return;
        }
        if (ranges && range != null && !rejectRanges) {
          served.add(range);
          expect(request.headers.value('if-match'), '"arc-fixture-30"');
          final pair = range.substring(6).split('-').map(int.parse).toList();
          response.statusCode = 206;
          response.headers.set('content-range',
            'bytes ${pair[0]}-${pair[1]}/${payload.length}');
          response.contentLength = pair[1] - pair[0] + 1;
          activeRanges++;
          if (activeRanges > peakRanges) peakRanges = activeRanges;
          await Future<void>.delayed(const Duration(milliseconds: 100));
          response.add(payload.sublist(pair[0], pair[1] + 1));
          await response.close();
          activeRanges--;
          return;
        }
        response.contentLength = payload.length;
        response.add(payload.sublist(0, 65536));
        await response.flush();
        response.add(tamper ? List.filled(payload.length - 65536, 0)
                            : payload.sublist(65536));
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    final source = GithubUpdateSource(clientFactory: () {
      final client = HttpClient(context: clientContext);
      client.findProxy = (_) => 'DIRECT';
      client.connectionFactory = (url, proxyHost, proxyPort) =>
          SecureSocket.startConnect('localhost', server.port,
            context: clientContext);
      return client;
    });
    final update = (await source.latest())!;
    expect(update.isNewerThan(const InstalledApp(
      version: '2.2.18', build: 29, abis: ['arm64-v8a'])), isTrue);
    final selected = update.assetFor(['arm64-v8a'])!;
    final file = File('${tmp.path}/download.apk');
    final progress = <int>[];
    await source.download(selected, file, UpdateDownload(), progress.add);
    expect(await file.readAsBytes(), payload);
    expect(progress.last, payload.length);
    expect(observed, [
      '/repos/$repo/releases/latest', '/repos/$repo/releases/tags/v2.2.19',
      selected.url.path, '/fixture.apk',
    ]);
    tamper = true;
    await expectLater(
      source.download(selected, file, UpdateDownload(), (_) {}),
      throwsFormatException,
    );
    tamper = false;
    ranges = true;
    payload = List.generate(4 * 1024 * 1024 + 13, (i) => i % 251);
    asset['size'] = payload.length;
    asset['digest'] = 'sha256:${sha256.convert(payload)}';
    final large = (await source.latest())!.assetFor(['arm64-v8a'])!;
    progress.clear();
    await source.download(large, file, UpdateDownload(), progress.add);
    expect(sha256.convert(await file.readAsBytes()).toString(), large.digest);
    expect(served.toSet().length, 4);
    expect(peakRanges, greaterThan(1));
    expect(progress.last, payload.length);
    rejectRanges = true;
    await source.download(large, file, UpdateDownload(), (_) {});
    expect(sha256.convert(await file.readAsBytes()).toString(), large.digest);
  });

}
