import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'library_state.dart';
import 'local_books.dart';

/// Import a user-supplied direct, publicly downloadable EPUB/TXT file.
//// No webpage scraping, cookies, bypassed access controls, paywalls or DRM.
class ArcLinkImportPage extends StatefulWidget {
  const ArcLinkImportPage({super.key, required this.books, required this.library});
  final LocalBookStore books;
  final LibraryState library;

  @override
  State<ArcLinkImportPage> createState() => _ArcLinkImportPageState();
}

class _ArcLinkImportPageState extends State<ArcLinkImportPage> {
  final url = TextEditingController();
  bool busy = false;
  int received = 0;
  int? expected;
  String? error;

  @override
  void dispose() {
    url.dispose();
    super.dispose();
  }

  Uri _validated(String source) {
    final uri = Uri.tryParse(source.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.host.isEmpty ||
        (uri.hasPort && uri.port != 443) ||
        uri.host.endsWith('.local') ||
        uri.host.endsWith('.internal') ||
        uri.host.toLowerCase() == 'localhost' ||
        InternetAddress.tryParse(uri.host) != null) {
      throw const FormatException('请使用公开网站上的 HTTPS 文件直链');
    }
    return uri;
  }

  Future<void> _import() async {
    if (busy) return;
    late Uri uri;
    try {
      uri = _validated(url.text);
    } catch (e) {
      setState(() => error = e.toString());
      return;
    }
    setState(() { busy = true; error = null; received = 0; expected = null; });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    File? temp;
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 20));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, 'ArcReader/1.5 personal ebook importer');
      final response = await request.close().timeout(const Duration(seconds: 40));
      if (response.isRedirect) {
        throw const FormatException('来源发生跳转，请使用最终文件的 HTTPS 直链');
      }
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('文件请求失败：HTTP ${response.statusCode}');
      }
      if (response.headers.contentType?.mimeType == 'text/html') {
        throw const FormatException('这是网页而非 EPUB/TXT 文件，可先使用网站提供的下载功能');
      }
      const cap = 100 * 1024 * 1024;
      if (response.contentLength > cap) throw const FormatException('单本文件上限 100 MB');
      final filename = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
      final ext = filename.toLowerCase().endsWith('.epub')
          ? '.epub' : filename.toLowerCase().endsWith('.txt')
          ? '.txt' : response.headers.contentType?.mimeType == 'application/epub+zip'
          ? '.epub' : response.headers.contentType?.mimeType == 'text/plain'
          ? '.txt' : '';
      if (ext.isEmpty) {
        throw const FormatException('目前仅支持直接下载的 EPUB/TXT 文件');
      }

      final folder = await getTemporaryDirectory();
      temp = File('${folder.path}/arc-link-${DateTime.now().microsecondsSinceEpoch}$ext');
      expected = response.contentLength > 0 ? response.contentLength : null;
      final sink = temp.openWrite();
      var total = 0;
      try {
        await for (final chunk in response.timeout(const Duration(seconds: 45))) {
          total += chunk.length;
          if (total > cap) throw const FormatException('下载超过 100 MB 上限');
          sink.add(chunk);
          if (mounted && (total - received >= 128 * 1024)) {
            setState(() => received = total);
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (total == 0) throw const FormatException('下载到的文件为空');
      final head = await temp.openRead(0, 256).fold<List<int>>(
        <int>[], (bytes, chunk) => bytes..addAll(chunk));
      if (ext == '.epub') {
        if (head.length < 4 || head[0] != 0x50 || head[1] != 0x4b ||
            head[2] != 0x03 || head[3] != 0x04) {
          throw const FormatException('内容不是有效 EPUB 压缩文件');
        }
      } else {
        final sample = String.fromCharCodes(head).trimLeft().toLowerCase();
        if (sample.startsWith('<!doctype html') || sample.startsWith('<html')) {
          throw const FormatException('站点返回了 HTML 页面，而不是纯文本文件');
        }
      }
      final basename = filename.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final cleanName = basename.toLowerCase().endsWith(ext)
          ? basename : '网络书籍$ext';
      final name = cleanName.length > 90 ? '网络书籍$ext' : cleanName;
      final book = await widget.books.importFile(name, temp.path);
      await widget.library.setLocalBookHidden(book.id, false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('电子书已保存到本地书架，可离线阅读')));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => error = '导入失败：$e');
    } finally {
      if (temp != null) {
        try { if (await temp.exists()) await temp.delete(); } catch (_) {}
      }
      client.close(force: true);
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('链接入库')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 32),
          children: [
            TextField(
              controller: url,
              maxLines: 3,
              minLines: 1,
              enabled: !busy,
              autofocus: true,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _import(),
              decoration: InputDecoration(
                prefixIcon: const Icon(CupertinoIcons.link),
                hintText: '粘贴 EPUB 或 TXT 的 HTTPS 下载链接',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18)),
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: busy ? null : _import,
              icon: busy
                ? const SizedBox.square(dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(CupertinoIcons.arrow_down_to_line),
              label: Text(busy ? '下载并解析中' : '下载并加入书架'),
            ),
            if (busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: expected == null
                  ? null : (received / expected!).clamp(0.0, 1.0)),
            ],
            if (error != null) ...[
              const SizedBox(height: 14),
              Text(error!, style: TextStyle(color: scheme.error)),
            ],
            const SizedBox(height: 24),
            Text('只支持来源允许下载的直接文件地址；普通作品网页、付费章节和受保护文件不适用。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}
