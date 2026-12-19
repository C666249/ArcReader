import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'arc_chapter_downloads.dart';
import 'arc_publisher_catalog.dart';
import 'arc_sources.dart';
import 'book_search.dart';
import 'catalog.dart';
import 'library_state.dart';
import 'local_books.dart';

class ArcEdition {
  const ArcEdition(
    this.title,
    this.author,
    this.source,
    this.url, {
    this.download = false,
    this.checksum,
    this.rule,
    this.aliases = const [],
  });

  final String title, author, source;
  final Uri url;
  final bool download;
  final String? checksum;
  final ArcRuleBook? rule;
  final List<String> aliases;

  String get badge => rule != null
      ? '书源'
      : download
      ? '入库'
      : '官网';
  String get action => rule != null
      ? '目录与下载'
      : download
      ? '下载到书架'
      : '打开官网';
}

class _ArcPagedQuery {
  _ArcPagedQuery(this.sources);
  final List<ArcLegadoSource> sources;
  final pages = <List<Novel>>[];
  final pending = <Novel>[];
  final ids = <int>{};
  int sourceIndex = 0;
  bool staticSearchComplete = false;
}

class ArcCatalogSearch extends NovelRepository {
  ArcCatalogSearch(this.shelf);
  final NovelRepository shelf;
  final _editions = <int, ArcEdition>{};
  final _searches = <(String, BookSearchField), _ArcPagedQuery>{};
  static const _snowmoon =
      'https://github.com/SaberOnGo/public-domain-books-translation/releases/download/'
      'snowmoon-v0.0.2/Snowmoon_zh-Hans_v0.0.2.epub';

  ArcEdition? edition(int id) => _editions[id];

  @override
  Future<List<Novel>> list() => shelf.list();
  @override
  Future<Novel?> find(int id) => shelf.find(id);
  @override
  Future<Novel> detail(Novel book) => shelf.detail(book);
  @override
  Future<List<NovelChapter>> chapters(int id) => shelf.chapters(id);
  @override
  Future<String> chapterContent(int id, NovelChapter chapter) =>
      shelf.chapterContent(id, chapter);
  @override
  Future<List<Novel>> search(String query) =>
      _lookup(query, BookSearchField.all);

  @override
  Future<NovelPage> searchFilteredPage(
    String query, {
    BookSearchField field = BookSearchField.all,
    int page = 1,
    bool refresh = false,
  }) async {
    if (query.trim().isEmpty ||
        field == BookSearchField.id ||
        field == BookSearchField.tags) {
      return shelf.searchFilteredPage(
        query,
        field: field,
        page: page,
        refresh: refresh,
      );
    }
    final key = (query.trim(), field);
    await ArcSourceRegistry.instance.load();
    if (refresh || !_searches.containsKey(key)) {
      _searches.remove(key);
      final ordered = ArcSourceRegistry.instance.rankedSources
          .where((s) => s.enabled && s.compatible).toList();
      _searches[key] = _ArcPagedQuery(ordered);
      if (_searches.length > 8) _searches.remove(_searches.keys.first);
    }
    final state = _searches[key]!;
    // Every page represents newly discovered editions. Search new sources
    // only when the user scrolls down into the next result page.
    while (state.pages.length < page) {
      var checked = 0;
      while (state.pending.isEmpty &&
          (!state.staticSearchComplete ||
              state.sourceIndex < state.sources.length) &&
          checked < 3) {
        const perBatch = 6;
        final batch = state.sources.skip(state.sourceIndex)
            .take(perBatch).toList();
        state.sourceIndex += batch.length;
        final includeStatic = !state.staticSearchComplete;
        state.staticSearchComplete = true;
        final results = await _lookup(
          key.$1, field, chosen: batch, includeStatic: includeStatic,
        );
        for (final novel in results) {
          if (state.ids.add(novel.id)) state.pending.add(novel);
        }
        checked++;
      }
      final take = state.pending.take(20).toList();
      state.pending.removeRange(0, take.length);
      state.pages.add(take);
      if (take.isEmpty) break;
    }
    final items = page <= state.pages.length
        ? state.pages[page - 1] : const <Novel>[];
    final hasMore = state.pending.isNotEmpty ||
        state.sourceIndex < state.sources.length;
    return NovelPage(
      items: List.unmodifiable(items),
      page: page,
      // An explicit forward cursor keeps scroll-triggered loadMore active
      // even when the current batch has fewer than 20 results.
      totalPages: hasMore ? page + 1 : page,
    );
  }

  Future<List<Novel>> _lookup(
    String query, BookSearchField field, {
    List<ArcLegadoSource>? chosen,
    bool includeStatic = true,
  }) async {
    final localPattern = BookSearch(query, field: field);
    final local = includeStatic ? shelf.list().then(
      (books) => books
          .where(
            (book) => localPattern.matches(
              title: book.title,
              author: book.author,
              tags: book.genre,
            ),
          )
          .toList(),
      onError: (Object _) => <Novel>[],
    ) : Future<List<Novel>>.value(<Novel>[]);
    await ChineseText.prepare();
    final pattern = BookSearch(_normalized(query), field: field);
    bool match(ArcEdition edition) => [edition.title, ...edition.aliases].any(
      (title) => pattern.matches(
        title: _normalized(title),
        author: _normalized(edition.author),
        tags: edition.source,
      ),
    );

    const classics = [
      (59, '西游记', '西遊記', '吴承恩'),
      (64, '三国演义', '三國演義', '罗贯中'),
      (44, '红楼梦', '紅樓夢', '曹雪芹'),
      (86, '水浒传', '水滸傳', '施耐庵'),
    ];
    final known = [
      for (final (id, title, original, author) in classics) ...[
        ArcEdition(
          title,
          author,
          '文硕阁 · 公版原著',
          Uri.https(
            'raw.githubusercontent.com',
            '/zhpelo/wenshuoge/main/ebookfiles/$id/文硕阁_$title.epub',
          ),
          download: true,
        ),
        ArcEdition(
          original,
          author,
          '中文维基文库',
          _wikiDownload(original),
          download: true,
        ),
      ],
      for (final book in ArcPublisherBook.titles)
        ArcEdition(
          book.title,
          book.author,
          book.edition,
          Uri.parse(book.address),
          aliases: book.aliases,
        ),
      ArcEdition(
        '雪月',
        '维塔利克·布特林',
        'LifeBook 书坊 · 授权简中 EPUB',
        Uri.parse(_snowmoon),
        download: true,
        aliases: const ['Snowmoon', 'Vitalik Buterin'],
        checksum:
            '76cfc68cf625c619d83678f786b41b7b602d2de66e77d275e35462b2dc72068d',
      ),
    ].where(match).toList();

    final exactKnown =
        field != BookSearchField.author &&
        known.any(
          (edition) => [edition.title, ...edition.aliases].any(
            (title) =>
                _normalized(title).toLowerCase() ==
                _normalized(query.trim()).toLowerCase(),
          ),
        );
    final localBooks = await local;
    await ArcSourceRegistry.instance.load();
    final configured = (chosen ??
            ArcSourceRegistry.instance.rankedSources.where(
              (source) => source.enabled && source.compatible,
            ).take(6).toList())
        .iterator;
    final remote = <ArcEdition>[];
    var reached = 0;
    Future<void> fetch(Future<List<ArcEdition>> Function() source) async {
      try {
        final books = await source().timeout(const Duration(seconds: 6));
        reached++;
        remote.addAll(books.where(match));
      } catch (_) {
        // A provider may be blocked or temporarily unavailable.
      }
    }

    final deadline = DateTime.now().add(const Duration(seconds: 8));
    Future<void> searchCustom() async {
      while (DateTime.now().isBefore(deadline) && configured.moveNext()) {
        final source = configured.current;
        await fetch(
          () async => [
            for (final hit in await ArcLegadoLite(source).search(query))
              ArcEdition(
                hit.title,
                hit.author,
                source.name,
                hit.url,
                rule: hit,
              ),
          ],
        );
      }
    }

    await Future.wait<void>([
      if (includeStatic && !exactKnown && field != BookSearchField.author)
        fetch(() => _wikisource(query)),
      if (includeStatic && !exactKnown) fetch(() => _gutenberg(query)),
      for (var i = 0; i < 4; i++) searchCustom(),
    ]).timeout(const Duration(seconds: 8), onTimeout: () => []);
    if (includeStatic && localBooks.isEmpty && known.isEmpty &&
        remote.isEmpty && reached == 0) {
      throw const FormatException('在线书源暂不可用。可重试或在「我的」里管理书源。');
    }

    final queryTitle = _normalized(query.trim()).toLowerCase();
    final sourceOrder = {
      for (final (index, source) in ArcSourceRegistry.instance.sources.indexed)
        source.name: index,
    };
    final online = remote.where((edition) => edition.rule != null).toList()
      ..sort((a, b) {
        final aExact = _normalized(a.title).toLowerCase() == queryTitle;
        final bExact = _normalized(b.title).toLowerCase() == queryTitle;
        if (aExact != bExact) return aExact ? -1 : 1;
        final sources = (sourceOrder[a.source] ?? 999).compareTo(
          sourceOrder[b.source] ?? 999,
        );
        return sources != 0 ? sources : a.title.compareTo(b.title);
      });
    final seen = <String>{};
    return [
      ...localBooks,
      for (final result in [
        ...online,
        if (includeStatic) ...known,
        ...remote.where((edition) => edition.rule == null),
      ])
        if (seen.add('${result.source}|${_normalized(result.title)}'))
          _remember(result),
    ];
  }

  String _normalized(String value) =>
      ChineseText.convert(value, const Locale('zh', 'TW'));

  Novel _remember(ArcEdition edition) {
    final hash = sha256.convert(utf8.encode(edition.url.toString())).bytes;
    final id =
        0x30000000 |
        (hash[0] & 0xf) << 24 |
        hash[1] << 16 |
        hash[2] << 8 |
        hash[3];
    _editions[id] = edition;
    return Novel(
      id: id,
      title: edition.title,
      author: edition.author,
      genre: edition.source,
      summary: edition.action,
      colors: const [Color(0xff586373), Color(0xff303948)],
    );
  }

  Future<Map> _json(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 8));
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'ArcReader/2.0 (https://github.com/C666249/personal-app-stack)',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != HttpStatus.ok)
        throw HttpException('HTTP ${response.statusCode}');
      final data = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 8))) {
        data.addAll(chunk);
        if (data.length > 2 * 1024 * 1024)
          throw const FormatException('书目响应过大');
      }
      final result = jsonDecode(utf8.decode(data));
      if (result is! Map || result['error'] != null) {
        throw const FormatException('书目响应无效');
      }
      return result;
    } finally {
      client.close(force: true);
    }
  }

  Uri _wikiDownload(String title) => Uri.https('ws-export.wmcloud.org', '/', {
    'lang': 'zh',
    'page': title,
    'format': 'epub-3',
  });

  Future<List<ArcEdition>> _wikisource(String query) async {
    final result = await _json(
      Uri.https('zh.wikisource.org', '/w/api.php', {
        'action': 'query',
        'list': 'search|prefixsearch',
        'srsearch': 'intitle:$query',
        'srnamespace': '0',
        'srprop': '',
        'srlimit': '20',
        'pssearch': query,
        'psnamespace': '0',
        'pslimit': '12',
        'format': 'json',
        'formatversion': '2',
      }),
    );
    if (result['query'] case final Map response) {
      return [
        for (final list in [
          response['search'],
          response['prefixsearch'],
        ].whereType<List>())
          for (final hit in list.whereType<Map>())
            if (hit['title'] case final String title)
              if (!title.contains('/'))
                ArcEdition(
                  title,
                  '',
                  '中文维基文库',
                  _wikiDownload(title),
                  download: true,
                ),
      ];
    }
    return const [];
  }

  Future<List<ArcEdition>> _gutenberg(String query) async {
    final json = await _json(
      Uri.https('gutendex.com', '/books/', {
        'search': query,
        'copyright': 'false',
      }),
    );
    final output = <ArcEdition>[];
    for (final book
        in (json['results'] as List? ?? const []).whereType<Map>()) {
      final title = book['title'];
      final formats = book['formats'];
      if (title is! String || book['copyright'] != false || formats is! Map)
        continue;
      final link = formats['application/epub+zip'];
      final url = link is String ? Uri.tryParse(link) : null;
      if (url == null || !_downloadHost(url, '古登堡')) continue;
      final authors = (book['authors'] as List? ?? const [])
          .whereType<Map>()
          .map((person) => person['name'])
          .whereType<String>()
          .join(' / ');
      output.add(ArcEdition(title, authors, '古登堡', url, download: true));
    }
    return output;
  }
}

bool _downloadHost(Uri url, String source) =>
    url.scheme == 'https' &&
    url.port == 443 &&
    url.userInfo.isEmpty &&
    switch (source) {
      '中文维基文库' => url.host == 'ws-export.wmcloud.org',
      '文硕阁 · 公版原著' =>
        url.host == 'raw.githubusercontent.com' &&
            url.path.startsWith('/zhpelo/wenshuoge/main/ebookfiles/') &&
            url.path.endsWith('.epub'),
      '古登堡' => ['www.gutenberg.org', 'gutenberg.org'].contains(url.host),
      _ => [
        'github.com',
        'release-assets.githubusercontent.com',
      ].contains(url.host),
    };

class ArcEditionPage extends StatefulWidget {
  const ArcEditionPage({
    super.key,
    required this.book,
    required this.edition,
    required this.coverHeroTag,
    required this.store,
    required this.library,
    required this.onRead,
  });

  final Novel book;
  final ArcEdition edition;
  final Object coverHeroTag;
  final LocalBookStore store;
  final LibraryState library;
  final void Function(BuildContext, Novel) onRead;

  @override
  State<ArcEditionPage> createState() => _ArcEditionPageState();
}

class _ArcEditionPageState extends State<ArcEditionPage> {
  bool busy = false;
  Novel? imported;
  String? error;

  Future<void> _activate() async {
    final edition = widget.edition;
    if (imported case final book?) {
      widget.onRead(context, book);
      return;
    }
    if (edition.rule case final rule?) {
      await pushNovelPage<void>(
        context,
        ArcRuleBookPage(
          book: rule,
          books: widget.store,
          library: widget.library,
        ),
        reduceMotion: widget.library.reduceMotion,
      );
      return;
    }
    if (!edition.download) {
      try {
        if (await launchUrl(edition.url, mode: LaunchMode.externalApplication))
          return;
      } catch (_) {}
      if (mounted) setState(() => error = '无法打开官网');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    Directory? temporary;
    try {
      var url = edition.url;
      HttpClientResponse? response;
      for (var i = 0; i < 4; i++) {
        if (!_downloadHost(url, edition.source)) {
          throw const FormatException('下载地址无法验证');
        }
        final request = await client
            .getUrl(url)
            .timeout(const Duration(seconds: 15));
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, 'ArcReader/2.0');
        final reply = await request.close().timeout(
          const Duration(seconds: 45),
        );
        if (!reply.isRedirect) {
          response = reply;
          break;
        }
        final address = reply.headers.value(HttpHeaders.locationHeader);
        if (address == null) break;
        await reply.drain<void>().timeout(const Duration(seconds: 8));
        url = url.resolve(address);
      }
      if (response == null || response.statusCode != HttpStatus.ok) {
        throw HttpException('书源下载失败 ${response?.statusCode ?? ''}');
      }
      const limit = 120 * 1024 * 1024;
      if (response.contentLength > limit)
        throw const FormatException('文件超过 120 MB');
      temporary = await (await getTemporaryDirectory()).createTemp('arc-epub-');
      final file = File('${temporary.path}/book.epub');
      final sink = file.openWrite();
      var size = 0;
      try {
        await for (final bytes in response.timeout(
          const Duration(seconds: 35),
        )) {
          size += bytes.length;
          if (size > limit) throw const FormatException('文件超过 120 MB');
          sink.add(bytes);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (edition.checksum case final expected?) {
        if ((await sha256.bind(file.openRead()).first).toString() != expected) {
          throw const FormatException('EPUB 校验未通过');
        }
      }
      final title = edition.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final book = await widget.store.importFile('$title.epub', file.path);
      await widget.library.setLocalBookHidden(book.id, false);
      if (mounted) setState(() => imported = book);
    } catch (_) {
      if (mounted) setState(() => error = '下载或入库失败，请重试');
    } finally {
      client.close(force: true);
      if (temporary != null) {
        try {
          await temporary.delete(recursive: true);
        } on FileSystemException {}
      }
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const AppText('书籍详情')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Center(
            child: NovelCover(
              widget.book,
              width: 124,
              height: 172,
              heroTag: widget.coverHeroTag,
            ),
          ),
          const SizedBox(height: 22),
          AppText(
            widget.book.title,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          AppText(
            [
              widget.book.author,
              widget.edition.source,
            ].where((value) => value.isNotEmpty).join(' · '),
          ),
          const SizedBox(height: 24),
          if (busy) const LinearProgressIndicator(),
          if (error case final message?) AppText(message),
          FilledButton(
            onPressed: busy ? null : _activate,
            child: AppText(
              imported != null ? '已入库 · 开始阅读' : widget.edition.action,
            ),
          ),
        ],
      ),
    ),
  );
}
