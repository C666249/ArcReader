import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:crypto/crypto.dart' show sha256;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_ui.dart';

/// Supported Legado subset: simple GET search URL with {{key}}, simple
/// JSONPath ($.a.b[*]) or HTML CSS text / href selectors. Everything else
/// is retained but disabled, not falsely advertised as compatible.
class ArcLegadoSource {
  ArcLegadoSource(this.raw, this.issues, {this.enabled = false});
  final Map<String, dynamic> raw;
  final List<String> issues;
  bool enabled;
  String get name => (raw['bookSourceName'] ?? '未命名书源').toString();
  String get website => (raw['bookSourceUrl'] ?? '').toString();
  String get id => website;
  bool get compatible => issues.isEmpty;

  static ArcLegadoSource? inspect(
    Map<String, dynamic> raw, {
    bool enabled = false,
  }) {
    if (raw['bookSourceUrl'] is! String) return null;
    final errors = <String>[];
    final base = Uri.tryParse(raw['bookSourceUrl'] as String);
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.port != 443 ||
        base.host == 'localhost' ||
        base.host.endsWith('.local') ||
        InternetAddress.tryParse(base.host) != null) {
      errors.add('仅支持公开 HTTPS 站点');
    }
    final search = (raw['searchUrl'] ?? '').toString();
    if (!search.contains('{{key}}')) errors.add('缺少 {{key}} 搜索参数');
    final template = search.replaceAll('{{key}}', 'arc');
    if (template.contains('{') || template.contains('}')) {
      errors.add('暂不支持动态 URL 脚本/请求体');
    }
    const requiredRules = {
      'ruleSearch': ['bookList', 'name', 'bookUrl'],
      'ruleToc': ['chapterList', 'chapterName', 'chapterUrl'],
      'ruleContent': ['content'],
    };
    for (final entry in requiredRules.entries) {
      final group = raw[entry.key];
      if (group is! Map ||
          entry.value.any(
            (field) =>
                group[field] is! String ||
                (group[field] as String).trim().isEmpty,
          )) {
        errors.add('缺少 ${entry.key} 必填规则');
      }
    }
    for (final kind in [
      'ruleSearch',
      'ruleBookInfo',
      'ruleToc',
      'ruleContent',
    ]) {
      final group = raw[kind];
      if (group is! Map) {
        if (kind != 'ruleBookInfo') errors.add('缺少 $kind');
        continue;
      }
      final usedFields = switch (kind) {
        'ruleSearch' => ['bookList', 'name', 'bookUrl', 'author'],
        'ruleBookInfo' => ['tocUrl'],
        'ruleToc' => ['chapterList', 'chapterName', 'chapterUrl', 'nextTocUrl', 'chapterCount'],
        _ => ['content', 'nextContentUrl'],
      };
      for (final key in usedFields) {
        final value = group[key];
        if (value is! String) continue;
        final q = value.toLowerCase();
        if (q.contains('@js:') ||
            q.contains('js:') ||
            q.contains('webview') ||
            q.contains('javascript:') ||
            q.contains('java.') ||
            q.contains('eval(')) {
          errors.add('含 JS / WebView 规则，暂不执行');
        }
        if (q.contains('@xpath:') ||
            q.startsWith('//') ||
            q.startsWith('@@')) {
          errors.add('含 XPath 规则，暂不支持');
        }
      }
    }
    final extra = raw['searchUrl']?.toString().toLowerCase() ?? '';
    if (extra.contains('method') ||
        extra.contains('post') ||
        extra.contains('charset') ||
        extra.contains('gbk')) {
      errors.add('暂不支持 POST / GBK 搜索');
    }
    // A small and predictable subset, never run untrusted JavaScript.
    for (final key in ['ruleToc', 'ruleContent']) {
      final field = raw[key];
      if (field is! Map) continue;
      for (final entry in field.values) {
        if (entry is String && entry.contains('{{')) {
          errors.add('暂不支持动态表达式');
        }
      }
    }
    return ArcLegadoSource(
      raw,
      errors.toSet().toList(),
      enabled: enabled && errors.isEmpty,
    );
  }

  Map<String, dynamic> toJson() => {'raw': raw, 'enabled': enabled};
}

class ArcRuleBook {
  const ArcRuleBook(this.title, this.author, this.url, this.source);
  final String title, author;
  final Uri url;
  final ArcLegadoSource source;
}

class ArcRuleChapter {
  const ArcRuleChapter(this.title, this.url);
  final String title;
  final Uri url;
}

/// A deliberately conservative portable Dart rule interpreter.
/// No JavaScript, cookies, login, WebView, CAPTCHA or paywall extraction.
class ArcLegadoLite {
  ArcLegadoLite(this.source, {this.onBytes});
  final ArcLegadoSource source;
  final void Function(int bytes)? onBytes;
  static final _requestSlots = <String, DateTime>{};
  static final _hostPace = <String, int>{};
  static final _hostCooldown = <String, DateTime>{};
  static final _hostFailures = <String, int>{};
  static final _hostSuccesses = <String, int>{};
  static String _downloadRetryMode = 'fixed';
  static int _fixedRetrySeconds = 30;

  // Download settings apply to failures only, never to successful page requests.
  static void configureDownloadRetry(String mode, int intervalSeconds) {
    final previous = _downloadRetryMode;
    _downloadRetryMode = mode == 'server' ? 'server' : 'fixed';
    _fixedRetrySeconds = intervalSeconds.clamp(5, 60).toInt();
    if (previous != _downloadRetryMode && _downloadRetryMode == 'fixed') {
      // Restore the existing 650 ms successful-request schedule.
      _hostPace.clear();
    }
  }
  static final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..idleTimeout = const Duration(seconds: 20);
  static final _responseCache = <Uri, (DateTime, String)>{};

  Uri _safe(String link, [Uri? parent]) {
    final host = Uri.parse(source.website);
    final url = (parent ?? host).resolve(link).removeFragment();
    if (url.scheme != 'https' ||
        url.host != host.host ||
        url.hasPort && url.port != 443 ||
        url.userInfo.isNotEmpty) {
      throw const FormatException('书源请求不得跨越原站域名或使用非 HTTPS');
    }
    return url;
  }

  /// Allocate request turns in a shared host queue. Re-check the block after
  /// waiting: a 429 may arrive while another worker is holding a reservation.
  Future<void> _waitHostTurn(String host) async {
    while (true) {
      final now = DateTime.now();
      final cooldown = _hostCooldown[host];
      if (cooldown != null && cooldown.isAfter(now)) {
        await Future<void>.delayed(cooldown.difference(now));
        continue;
      }
      final next = _requestSlots[host];
      final start = next != null && next.isAfter(now) ? next : now;
      _requestSlots[host] = start.add(
        Duration(milliseconds: _hostPace[host] ?? 650),
      );
      if (start.isAfter(now)) {
        await Future<void>.delayed(start.difference(now));
      }
      final updated = _hostCooldown[host];
      if (updated == null || !updated.isAfter(DateTime.now())) return;
    }
  }

  void _noteServerFailure(String host, int status, String? retryAfter) {
    if (status != 429 && status != 502 && status != 503 &&
        status != 504) return;
    final failures = ((_hostFailures[host] ?? 0) + 1).clamp(1, 5).toInt();
    _hostFailures[host] = failures;
    if (_downloadRetryMode == 'server') {
      final pace = _hostPace[host] ?? 650;
      _hostPace[host] = status == 429
          ? (pace * 1.7).round().clamp(1250, 6500).toInt()
          : (pace * 1.25).round().clamp(750, 3500).toInt();
    }
    // Fixed mode does not slow successful chapters; server mode adapts.
    var seconds = _downloadRetryMode == 'fixed'
        ? _fixedRetrySeconds
        : status == 429
        ? 15 * (1 << (failures - 1).clamp(0, 3).toInt())
        : 3 * (1 << (failures - 1).clamp(0, 3).toInt());
    // The server's Retry-After (seconds or HTTP date) is a lower bound.
    if (retryAfter != null) {
      int? hint = int.tryParse(retryAfter.trim());
      if (hint == null) {
        try {
          hint = HttpDate.parse(retryAfter)
              .difference(DateTime.now()).inSeconds + 1;
        } catch (_) {}
      }
      if (hint != null && hint > seconds) seconds = hint;
    }
    final until = DateTime.now().add(Duration(seconds: seconds));
    final previous = _hostCooldown[host];
    if (previous == null || previous.isBefore(until)) {
      _hostCooldown[host] = until;
    }
  }

  Future<String> _get(Uri url) async {
    final cached = _responseCache[url];
    if (cached != null && DateTime.now().difference(cached.$1).inSeconds < 90) {
      return cached.$2;
    }
    await _waitHostTurn(url.host);
    final request = await _client.getUrl(url).timeout(const Duration(seconds: 8));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader, 'ArcReader/2.2.8');
    final response = await request.close().timeout(const Duration(seconds: 12));
    if (response.isRedirect) throw const FormatException('书源重定向，停止访问');
    if (response.statusCode != 200) {
      _noteServerFailure(
        url.host, response.statusCode, response.headers.value('retry-after'),
      );
      try {
        await response.drain<void>().timeout(const Duration(seconds: 3));
      } catch (_) {}
      throw HttpException('书源返回 HTTP ${response.statusCode}', uri: url);
    }
    _hostFailures[url.host] = 0;
    final successes = (_hostSuccesses[url.host] ?? 0) + 1;
    _hostSuccesses[url.host] = successes;
    if (successes % 80 == 0 && _hostPace.containsKey(url.host)) {
      _hostPace[url.host] =
          (_hostPace[url.host]! * .9).round().clamp(650, 6500).toInt();
    }
    const max = 3 * 1024 * 1024;
    if (response.contentLength > max) {
      throw const FormatException('书源正文过大');
    }
    final bytes = BytesBuilder(copy: false);
    var received = 0;
    await for (final chunk in response.timeout(const Duration(seconds: 15))) {
      bytes.add(chunk);
      received += chunk.length;
      onBytes?.call(chunk.length);
      if (received > max) throw const FormatException('书源正文超出限制');
    }
    final body = utf8.decode(bytes.takeBytes(), allowMalformed: false);
    if (received <= 256 * 1024) {
      if (_responseCache.length >= 48) {
        _responseCache.remove(_responseCache.keys.first);
      }
      _responseCache[url] = (DateTime.now(), body);
    }
    return body;
  }

  dynamic _jsonpath(dynamic value, String raw) {
    String expression = raw.trim();
    if (expression.startsWith('@json:')) {
      expression = expression.substring(6).trim();
    }
    if (expression == r'$') return value;
    if (!expression.startsWith(r'$.')) return null;
    dynamic current = value;
    for (final token in expression.substring(2).split('.')) {
      final match = RegExp(r'^([^\[\]]+)(?:\[(\*|\d+)\])?$').firstMatch(token);
      if (match == null) return null;
      if (current is! Map) return null;
      current = current[match.group(1)];
      if (match.group(2) == '*') {
        if (current is! List) return null;
      } else if (match.group(2) != null) {
        if (current is! List) return null;
        final index = int.parse(match.group(2)!);
        if (index >= current.length) return null;
        current = current[index];
      }
    }
    return current;
  }

  bool _isJsonRule(String rule) =>
      rule.trim() == r'$' ||
      rule.trimLeft().startsWith(r'$.') ||
      rule.trimLeft().startsWith('@json:');

  String _css(String rule) {
    final value = rule.trim();
    return value.startsWith('@css:') ? value.substring(5) : value;
  }

  String _selector(String rule) {
    var q = rule.trim();
    q = q.replaceAllMapped(
      RegExp(r'\bclass\.([a-zA-Z0-9_-]+)'),
      (m) => '.${m.group(1)}',
    );
    q = q.replaceAllMapped(
      RegExp(r'\bid\.([a-zA-Z0-9_-]+)'),
      (m) => '#${m.group(1)}',
    );
    q = q.replaceAllMapped(
      RegExp(r'\btag\.([a-zA-Z0-9_-]+)'),
      (m) => m.group(1)!,
    );
    return q;
  }

  List<dynamic> _list(dynamic input, String rule) {
    if (_isJsonRule(rule)) {
      final result = _jsonpath(input, rule);
      return result is List
          ? result
          : result == null
          ? []
          : [result];
    }
    final doc = html_parser.parse(input is String ? input : '');
    final chain = _css(rule).split('##').first.split('@');
    final css = chain.map(_selector).join(' ').trim();
    try {
      return doc.querySelectorAll(css);
    } catch (_) {
      return const [];
    }
  }

  String _string(dynamic input, String rule) {
    // Safe subset of Legado: || first nonempty, && join, ## regex replacement.
    // Never evaluate third-party JavaScript.
    if (rule.contains('||')) {
      for (final part in rule.split('||')) {
        final value = _string(input, part);
        if (value.isNotEmpty) return value;
      }
      return '';
    }
    if (rule.contains('&&')) {
      return rule.split('&&').map((part) => _string(input, part))
          .where((part) => part.isNotEmpty).join('\n');
    }
    final fragments = rule.split('##');
    final value = _plainString(input, fragments.first);
    if (fragments.length < 2 || fragments[1].isEmpty ||
        fragments[1].length > 180 || value.length > 180000) return value;
    try {
      final regex = RegExp(fragments[1]);
      final replacement = fragments.length > 2
          ? fragments[2].split('###').first : '';
      return value.replaceAll(regex, replacement).trim();
    } catch (_) {
      return value;
    }
  }

  String _plainString(dynamic input, String rule) {
    if (_isJsonRule(rule)) {
      return (_jsonpath(input, rule) ?? '').toString().trim();
    }
    if (rule.trim().isEmpty) return '';
    final parts = _css(rule).split('@');
    final attribute = parts.length > 1 ? parts.last : 'text';
    final selector = _selector(
      parts.length > 1 ? parts.sublist(0, parts.length - 1).join(' ') : rule,
    );
    dynamic node = input;
    if (selector.trim().isNotEmpty) {
      try {
        node = input.querySelector(selector);
      } catch (_) {
        node = null;
      }
    }
    if (node == null) return '';
    if (attribute == 'href' ||
        attribute == 'src' ||
        attribute == 'alt' ||
        attribute == 'content' ||
        attribute.startsWith('data-')) {
      return (node.attributes?[attribute] ?? '').toString().trim();
    }
    if (attribute == 'html') return node.innerHtml?.toString() ?? '';
    if (attribute == 'ownText' && node is dom.Element) {
      return node.nodes
          .whereType<dom.Text>()
          .map((text) => text.data)
          .join()
          .trim();
    }
    if (attribute == 'lines' && node is dom.Element) {
      final text = StringBuffer();
      void walk(dom.Node child) {
        if (child is dom.Text) {
          text.write(child.data);
          return;
        }
        if (child is dom.Element) {
          if (const {'script', 'style', 'iframe'}.contains(child.localName))
            return;
          if (child.localName == 'br') text.writeln();
        }
        for (final part in child.nodes) {
          walk(part);
        }
        if (child is dom.Element && child.localName == 'p') text.writeln();
      }

      walk(node);
      return text
          .toString()
          .split(RegExp(r'[\r\n]+'))
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .join('\n\n');
    }
    if (attribute == 'paragraphs' && node is dom.Element) {
      final paragraphs = node
          .querySelectorAll('p')
          .map((paragraph) => paragraph.text.trim())
          .where((text) => text.isNotEmpty)
          .join('\n\n');
      if (paragraphs.isNotEmpty) return paragraphs;
    }
    return (node.text ?? '').toString().trim();
  }

  Future<List<ArcRuleBook>> search(String keyword) async {
    if (!source.enabled || !source.compatible) return const [];
    final urlTemplate = (source.raw['searchUrl'] ?? '').toString();
    final url = _safe(
      urlTemplate.replaceAll('{{key}}', Uri.encodeQueryComponent(keyword)),
    );
    final response = await _get(url);
    final group = Map<String, dynamic>.from(source.raw['ruleSearch'] as Map);
    final listRule = (group['bookList'] ?? '').toString();
    final body = _isJsonRule(listRule) ? jsonDecode(response) : response;
    final entries = _list(body, listRule);
    final output = <ArcRuleBook>[];
    for (final item in entries.take(40)) {
      final title = _string(item, (group['name'] ?? '').toString());
      final author = _string(
        item,
        (group['author'] ?? '').toString(),
      ).replaceFirst(RegExp(r'^作者[：:]\s*'), '');
      final bookUrl = _string(item, (group['bookUrl'] ?? '').toString());
      if (title.isEmpty || bookUrl.isEmpty) continue;
      try {
        output.add(ArcRuleBook(title, author, _safe(bookUrl, url), source));
      } catch (_) {}
    }
    return output;
  }

  Future<List<ArcRuleChapter>> chapters(ArcRuleBook book) async {
    final details = await _get(_safe(book.url.toString()));
    final info = source.raw['ruleBookInfo'];
    var toc = book.url;
    if (info is Map && info['tocUrl'] is String) {
      final rule = info['tocUrl'] as String;
      if (rule.trim().isNotEmpty) {
        final data = _isJsonRule(rule)
            ? jsonDecode(details)
            : html_parser.parse(details);
        final path = _string(data, rule);
        if (path.isNotEmpty) toc = _safe(path, book.url);
      }
    }
    final rules = Map<String, dynamic>.from(source.raw['ruleToc'] as Map);
    final listRule = (rules['chapterList'] ?? '').toString();
    final nextRule = (rules['nextTocUrl'] ?? '').toString();
    final countRule = (rules['chapterCount'] ?? '').toString();
    final visited = <Uri>{};
    final seen = <Uri>{};
    final items = <ArcRuleChapter>[];
    int? expectedCount;
    var address = toc;
    while (true) {
      if (visited.length >= 40 || !visited.add(address)) {
        throw const FormatException('目录分页异常，请重试');
      }
      final body = address == book.url ? details : await _get(address);
      final data = _isJsonRule(listRule) ? jsonDecode(body) : body;
      final parsed = data is String ? html_parser.parse(data) : data;
      if (visited.length == 1 && countRule.isNotEmpty) {
        expectedCount = int.tryParse(_string(parsed, countRule));
        if (expectedCount == null || expectedCount <= 0) {
          throw const FormatException('书源未提供有效的目录总数');
        }
      }
      for (final item in _list(data, listRule)) {
        final title = _string(item, (rules['chapterName'] ?? '').toString());
        final path = _string(item, (rules['chapterUrl'] ?? '').toString());
        if (title.isEmpty || path.isEmpty) continue;
        try {
          final url = _safe(path, address);
          if (seen.add(url)) items.add(ArcRuleChapter(title, url));
        } on FormatException {
          // Skip navigation links that do not stay on the source host.
        }
      }
      if (items.length > 4000) throw const FormatException('目录章节过多');
      final next = _string(parsed, nextRule);
      if (next.isEmpty) break;
      address = _safe(next, address);
    }
    if (expectedCount != null && expectedCount != items.length) {
      throw FormatException('目录不完整：已读 ${items.length} / $expectedCount 条');
    }
    return items;
  }

  Future<String> content(ArcRuleChapter chapter) async {
    final rules = Map<String, dynamic>.from(source.raw['ruleContent'] as Map);
    final rule = (rules['content'] ?? '').toString();
    final nextRule = (rules['nextContentUrl'] ?? '').toString();
    final original = _safe(chapter.url.toString());
    final pages = <String>[];
    final visited = <Uri>{};
    final pageMarker = RegExp(r'^第[（(](\d+)/(\d+)[）)]页$');
    int? expectedPages;
    var address = original;
    while (true) {
      if (visited.length >= 15 || !visited.add(address)) {
        throw const FormatException('正文分页异常，请重试');
      }
      final body = await _get(address);
      final data = _isJsonRule(rule)
          ? jsonDecode(body)
          : html_parser.parse(body);
      final result = _string(data, rule);
      if (result.length < 20) {
        throw const FormatException('正文为空或未命中规则，不能算作下载成功');
      }
      final lines = result.split('\n\n');
      if (nextRule.isNotEmpty) {
        for (final line in lines) {
          final marker = pageMarker.firstMatch(line);
          if (marker == null) continue;
          expectedPages ??= int.parse(marker.group(2)!);
          if (int.parse(marker.group(1)!) != pages.length + 1) {
            throw const FormatException('正文分页顺序异常');
          }
        }
      }
      pages.add(
        lines
            .where(
              (line) => line != chapter.title && !pageMarker.hasMatch(line),
            )
            .join('\n\n'),
      );
      final next = _string(data, nextRule);
      if (next.isEmpty) break;
      final resolved = _safe(next, address);
      final sameChapter = original.path.replaceFirst(RegExp(r'\.html$'), '');
      // Continue only along numbered pages of this chapter. Some sites label
      // both the last page and the actual next chapter with the same link ID.
      if (resolved.path.replaceFirst(RegExp(r'[_-]\d+\.html$'), '') !=
          sameChapter)
        break;
      address = resolved;
    }
    if (expectedPages != null && expectedPages != pages.length) {
      throw FormatException('正文未读全：${pages.length} / $expectedPages 页');
    }
    return pages.join('\n\n');
  }
}

/// The site exposes its search, catalog, and chapter content as HTML.
/// The built-in entry stores selectors and URLs only.
ArcLegadoSource arcShuhaigeSource({
  bool enabled = true,
}) => ArcLegadoSource.inspect({
  'bookSourceName': '书海阁',
  'bookSourceUrl': 'https://book.washai.net/',
  'searchUrl': '/book/bookclass.html?k={{key}}',
  'ruleSearch': {
    'bookList': '#bookList .classBookCard',
    'name': '.classBookTitle a@text',
    'author': '.classBookAuthor a@text',
    'bookUrl': '.classBookTitle a@href',
  },
  'ruleBookInfo': {'tocUrl': '#allIndexLink@href'},
  'ruleToc': {
    'chapterList': '#bookIndexList li[data-index-id]',
    'chapterName': 'a@ownText',
    'chapterUrl': 'a@href',
    'chapterCount': '#indexPager@data-total',
    'nextTocUrl': 'link[rel="next"]@href',
  },
  'ruleContent': {
    'content':
        '#showReading .readChapterPrimaryBlock .readChapterAppendBody@paragraphs',
  },
}, enabled: enabled)!;

// Search and catalog selectors adapted from So Novel, then verified against
// live chapters including each site's numbered continuation pages.
ArcLegadoSource arcD8Source() => ArcLegadoSource.inspect({
  'bookSourceName': '第八中文网',
  'bookSourceUrl': 'https://www.d8zw.com/',
  'searchUrl': '/search.php?q={{key}}',
  'ruleSearch': {
    'bookList': '.box.hot dl',
    'name': 'dt img@alt',
    'author': 'dd.book_other span@text',
    'bookUrl': 'dd h3 a@href',
  },
  'ruleToc': {
    'chapterList': '.book_list2 > ul > li > a',
    'chapterName': '@text',
    'chapterUrl': '@href',
    'nextTocUrl': '.pagination li.active + li > a[href]:not([aria-label])@href',
  },
  'ruleContent': {
    'content': 'article.font_max@lines',
    'nextContentUrl': '#next1@href',
  },
}, enabled: true)!;

ArcLegadoSource arcSuduSource() => ArcLegadoSource.inspect({
  'bookSourceName': '速读谷',
  'bookSourceUrl': 'https://www.suduguu.com/',
  'searchUrl': '/i/sor.aspx?key={{key}}',
  'ruleSearch': {
    'bookList': '.container .item',
    'name': 'h3 a@text',
    'author': '.itemtxt a[href^="/zuozhe/"]@text',
    'bookUrl': 'h3 a@href',
  },
  'ruleToc': {
    'chapterList': '#list > ul > li > a',
    'chapterName': '@text',
    'chapterUrl': '@href',
    'nextTocUrl': '#pages > a.gr@href',
  },
  'ruleContent': {
    'content': '.con@paragraphs',
    'nextContentUrl': '.prenext > span:last-child a@href',
  },
}, enabled: true)!;

class ArcSourceRegistry extends ChangeNotifier {
  ArcSourceRegistry._();
  static final instance = ArcSourceRegistry._();
  final _sources = <ArcLegadoSource>[];
  final _bundledSources = <ArcLegadoSource>[];
  final _builtIns = [arcShuhaigeSource(), arcD8Source(), arcSuduSource()];
  Future<void>? _loading;
  List<ArcLegadoSource> get sources =>
      List.unmodifiable([..._builtIns, ..._sources, ..._bundledSources]);
  bool isBuiltIn(ArcLegadoSource source) => _builtIns.contains(source);
  bool isBundled(ArcLegadoSource source) => _bundledSources.contains(source);
  bool _sameBuiltIn(ArcLegadoSource source) =>
      _builtIns.any((item) => _host(item) == _host(source));
  static String? _host(ArcLegadoSource source) =>
      Uri.tryParse(source.website)?.host;
  static String _builtInKey(ArcLegadoSource source) =>
      _host(source) == 'book.washai.net'
      ? 'arc_reader_shuhaige_enabled'
      : 'arc_reader_source_enabled_${_host(source)}';
  static const key = 'arc_reader_legado_sources_v1';
  static const bulkEnabledKey = 'arc_reader_bundled_bulk_enabled_v1';
  static const maxSources = 4096;
  static const maxImportBytes = 24 * 1024 * 1024;
  static String _bundleKey(ArcLegadoSource source) =>
      'arc_reader_bundle_enabled_${sha256.convert(utf8.encode(source.id))}';

  Future<void> load() => _loading ??= _restore();

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    for (final source in _builtIns) {
      source.enabled = prefs.getBool(_builtInKey(source)) ?? true;
    }
    final raw = prefs.getString(key);
    if (raw != null) {
      try {
        final items = jsonDecode(raw);
        if (items is List) {
          for (final item in items) {
            if (item is! Map || item['raw'] is! Map) continue;
            final config = ArcLegadoSource.inspect(
              Map<String, dynamic>.from(item['raw'] as Map),
              enabled: item['enabled'] == true,
            );
            if (config != null && _sources.length < maxSources &&
                !_sameBuiltIn(config)) {
              _sources.add(config);
            }
          }
        }
      } catch (_) {}
    }
    final bulkEnabled = prefs.getBool(bulkEnabledKey) ?? false;
    // Preinstalled rules are not copied to SharedPreferences: this prevents
    // a multi-megabyte preference write and keeps existing local settings.
    try {
      final bundledJson = await rootBundle.loadString(
        'assets/arc_legado_bundle.json',
      );
      final bundle = jsonDecode(bundledJson);
      final known = <String>{
        for (final source in [..._builtIns, ..._sources]) source.id,
      };
      if (bundle is List) {
        for (final item in bundle) {
          if (item is! Map || item['bookSourceUrl'] is! String) continue;
          final source = ArcLegadoSource.inspect(
            Map<String, dynamic>.from(item),
          );
          if (source == null || !known.add(source.id) ||
              _bundledSources.length >= 3000) continue;
          source.enabled = source.compatible &&
              (prefs.getBool(_bundleKey(source)) ?? bulkEnabled);
          _bundledSources.add(source);
        }
      }
    } catch (_) {
      // The built-in and user-imported sources remain available without asset.
    }
    notifyListeners();
  }

  Future<int> importJson(String input) async {
    if (utf8.encode(input).length > maxImportBytes) {
      throw const FormatException('书源 JSON 不得超过 24MB');
    }
    await load();
    final data = jsonDecode(input);
    final items = data is List ? data : [data];
    var added = 0;
    for (final item in items) {
      if (item is! Map) continue;
      final entry = ArcLegadoSource.inspect(Map<String, dynamic>.from(item));
      if (entry == null || _sameBuiltIn(entry) ||
          _bundledSources.any((saved) => saved.id == entry.id)) continue;
      final index = _sources.indexWhere((e) => e.id == entry.id);
      if (index >= 0) {
        entry.enabled = entry.compatible && _sources[index].enabled;
        _sources[index] = entry;
      } else if (_sources.length < maxSources) {
        _sources.add(entry);
        added++;
      }
    }
    await save();
    return added;
  }

  // Explicit user action only: do not activate unverified incompatible rules.
  // Source searches are still bounded and paged, even after enabling all.
  Future<int> setAllCompatible(bool enabled) async {
    await load();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(bulkEnabledKey, enabled);
    var count = 0;
    for (final source in _builtIns) {
      if (!source.compatible) continue;
      source.enabled = enabled;
      await prefs.setBool(_builtInKey(source), enabled);
      count++;
    }
    for (final source in _bundledSources) {
      if (!source.compatible) continue;
      source.enabled = enabled;
      // Clear legacy per-source override so the new bulk default wins.
      if (prefs.containsKey(_bundleKey(source))) {
        await prefs.remove(_bundleKey(source));
      }
      count++;
    }
    for (final source in _sources) {
      if (!source.compatible) continue;
      source.enabled = enabled;
      count++;
    }
    await save();
    return count;
  }

  // Tested built-in sources are ranked first. For imported rules, the list
  // order is not a fabricated popularity or reliability measurement.
  List<ArcLegadoSource> get rankedSources {
    final all = sources.toList();
    all.sort((a, b) {
      final aRank = isBuiltIn(a) ? 0 : a.compatible ? 1 : 2;
      final bRank = isBuiltIn(b) ? 0 : b.compatible ? 1 : 2;
      return aRank.compareTo(bRank);
    });
    return all;
  }

  Future<void> toggle(ArcLegadoSource source, bool value) async {
    if (!source.compatible) return;
    source.enabled = value;
    if (isBuiltIn(source) || isBundled(source)) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(
        isBuiltIn(source) ? _builtInKey(source) : _bundleKey(source), value,
      );
      notifyListeners();
    } else {
      await save();
    }
  }

  Future<void> remove(ArcLegadoSource source) async {
    _sources.remove(source);
    await save();
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      key,
      jsonEncode(_sources.map((e) => e.toJson()).toList()),
    );
    notifyListeners();
  }
}

class ArcSourceManagerPage extends StatefulWidget {
  const ArcSourceManagerPage({super.key});
  @override
  State<ArcSourceManagerPage> createState() => _ArcSourceManagerPageState();
}

class _ArcSourceManagerPageState extends State<ArcSourceManagerPage> {
  final manager = ArcSourceRegistry.instance;
  bool busy = false;
  String filter = '';
  int sourceFilter = 1; // Default: show compatible sources only.
  String? note;
  @override
  void initState() {
    super.initState();
    unawaited(manager.load());
  }

  Future<void> _bulkToggle(bool value) async {
    if (busy) return;
    final count = manager.sources.where((s) => s.compatible).length;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(value ? '启用全部兼容书源？' : '停用全部兼容书源？'),
        content: Text(
          '将${value ? '启用' : '停用'} $count 个可解析书源。'
          '不兼容的规则不会被强制执行；搜索仍按批次请求，'
          '但启用更多书源可能增加请求量。'
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    setState(() => busy = true);
    try {
      final changed = await manager.setAllCompatible(value);
      if (mounted) setState(() => note =
          '已${value ? '启用' : '停用'} $changed 条兼容书源，搜索采用按需分批模式');
    } catch (e) {
      if (mounted) setState(() => note = '批量操作失败：$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _importText(String text) async {
    try {
      final count = await manager.importJson(text);
      if (mounted) setState(() => note = '导入 $count 个新书源，部分复杂规则会保留但禁用');
    } catch (e) {
      if (mounted) setState(() => note = '导入失败：$e');
    }
  }

  Future<void> _local() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      if (file.size > ArcSourceRegistry.maxImportBytes) {
        throw const FormatException('书源文件超过 24MB');
      }
      final bytes = file.bytes;
      if (bytes == null) throw const FormatException('无法读取选中的书源文件');
      await _importText(utf8.decode(bytes));
    } catch (e) {
      if (mounted) setState(() => note = '读取失败：$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _network() async {
    final input = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('网络导入 JSON'),
        content: TextField(
          controller: input,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: 'https://.../sources.json',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, input.text),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    input.dispose();
    if (url == null || url.isEmpty || busy) return;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.hasPort && uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.host == 'localhost' ||
        InternetAddress.tryParse(uri.host) != null) {
      setState(() => note = '仅支持公开 HTTPS JSON 地址');
      return;
    }
    setState(() => busy = true);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 18));
      req.followRedirects = false;
      final reply = await req.close().timeout(const Duration(seconds: 20));
      if (reply.isRedirect || reply.statusCode != 200) {
        throw const FormatException('下载失败或发生跳转');
      }
      const max = ArcSourceRegistry.maxImportBytes;
      final bytes = <int>[];
      await for (final chunk in reply.timeout(const Duration(seconds: 25))) {
        bytes.addAll(chunk);
        if (bytes.length > max) throw const FormatException('文件超过 24MB');
      }
      await _importText(utf8.decode(bytes));
    } catch (e) {
      if (mounted) setState(() => note = '导入失败：$e');
    } finally {
      client.close(force: true);
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _diagnose(ArcLegadoSource source) async {
    var keyword = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('测试 ${source.name}'),
        content: TextField(
          autofocus: true,
          onChanged: (value) => keyword = value.trim(),
          onSubmitted: (_) => Navigator.pop(dialog, true),
          decoration: const InputDecoration(hintText: '输入该书源已有的书名'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('测试'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || keyword.isEmpty || busy) return;
    setState(() {
      busy = true;
      note = '正在测试 ${source.name}…';
    });
    final engine = ArcLegadoLite(
      ArcLegadoSource(source.raw, source.issues, enabled: true),
    );
    var stage = '搜索';
    try {
      final books = await engine.search(keyword);
      if (books.isEmpty) throw const FormatException('未返回匹配书目');
      final book = books.firstWhere(
        (book) => book.title.contains(keyword),
        orElse: () => books.first,
      );
      stage = '目录';
      final chapters = await engine.chapters(book);
      if (chapters.isEmpty) throw const FormatException('未读到章节');
      stage = '首章正文';
      await engine.content(chapters.first);
      if (mounted)
        setState(
          () => note = '《${book.title}》可搜索，找到 ${chapters.length} 章，首章正文可读取',
        );
    } catch (error) {
      if (mounted) setState(() => note = '${source.name} · ${stage}失败：$error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('书源管理')),
    body: AnimatedBuilder(
      animation: manager,
      builder: (context, _) {
        final all = manager.rankedSources;
        final query = filter.trim().toLowerCase();
        final visible = all.where((source) {
          if (sourceFilter == 1 && !source.compatible) return false;
          if (sourceFilter == 2 && !source.enabled) return false;
          return query.isEmpty ||
              source.name.toLowerCase().contains(query) ||
              source.website.toLowerCase().contains(query) ||
              (source.raw['bookSourceGroup'] ?? '').toString()
                  .toLowerCase().contains(query);
        }).toList();
        final compatible = all.where((source) => source.compatible).length;
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          itemCount: visible.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: JellyTapSurface(
                          onTap: busy ? null : _local,
                          child: const Padding(
                            padding: EdgeInsets.all(13),
                            child: Row(
                              children: [
                                Icon(CupertinoIcons.doc),
                                SizedBox(width: 8),
                                Text('本地导入'),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: JellyTapSurface(
                          onTap: busy ? null : _network,
                          child: const Padding(
                            padding: EdgeInsets.all(13),
                            child: Row(
                              children: [
                                Icon(CupertinoIcons.cloud_download),
                                SizedBox(width: 8),
                                Text('网络导入'),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (busy) const LinearProgressIndicator(minHeight: 2),
                  if (note != null)
                    Padding(padding: const EdgeInsets.all(12), child: Text(note!)),
                  const SizedBox(height: 12),
                  TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(CupertinoIcons.search),
                      hintText: '搜索书源名称或网址',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => setState(() => filter = value),
                  ),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 4, children: [
                    ChoiceChip(
                      label: const Text('仅兼容'),
                      selected: sourceFilter == 1,
                      onSelected: (_) => setState(() => sourceFilter = 1),
                    ),
                    ChoiceChip(
                      label: const Text('已启用'),
                      selected: sourceFilter == 2,
                      onSelected: (_) => setState(() => sourceFilter = 2),
                    ),
                    ChoiceChip(
                      label: const Text('全部'),
                      selected: sourceFilter == 0,
                      onSelected: (_) => setState(() => sourceFilter = 0),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(CupertinoIcons.check_mark_circled),
                          label: const Text('全部启用'),
                          onPressed: busy ? null : () => _bulkToggle(true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(CupertinoIcons.clear_circled),
                          label: const Text('全部停用'),
                          onPressed: busy ? null : () => _bulkToggle(false),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '共 ${all.length} 条书源 · ${compatible} 条规则兼容',
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    '默认仅看兼容规则。支持简单 GET、CSS/JSONPath、正则替换及备用/组合规则；不执行 JS。',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  if (visible.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: Text('没有匹配的书源')),
                    ),
                  const SizedBox(height: 10),
                ],
              );
            }
            final source = visible[index - 1];
            return Card(
              child: ListTile(
                title: Text(
                  source.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: source.compatible && !busy
                    ? () => _diagnose(source)
                    : null,
                subtitle: Text(
                  source.compatible
                      ? (source.enabled ? '已启用 · 点此测试' : '待启用 · 点此测试')
                      : '暂不兼容：${source.issues.join('；')}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: source.enabled,
                      onChanged: source.compatible
                          ? (v) => manager.toggle(source, v)
                          : null,
                    ),
                    if (!manager.isBuiltIn(source) && !manager.isBundled(source))
                      IconButton(
                        icon: const Icon(CupertinoIcons.trash, size: 17),
                        tooltip: '删除书源',
                        onPressed: () => manager.remove(source),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ),
  );
}
