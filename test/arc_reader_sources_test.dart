import 'dart:io';

import 'package:flutter/material.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wenku8_flutter/arc_catalog_search.dart';
import 'package:wenku8_flutter/arc_online_repository.dart';
import 'package:wenku8_flutter/book_search.dart';
import 'package:wenku8_flutter/catalog.dart';
import 'package:wenku8_flutter/arc_sources.dart';
import 'package:wenku8_flutter/local_books.dart';

class _LiveHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) => HttpClient.findProxyFromEnvironment(uri);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a source needs all three rule stages and a public HTTPS base', () {
    final source = <String, dynamic>{
      'bookSourceUrl': 'https://example.org/',
      'searchUrl': 'https://example.org/search?q={{key}}',
      'ruleSearch': {
        'bookList': '@css:.book',
        'name': '@css:.name',
        'bookUrl': '@css:a@href',
      },
      'ruleToc': {
        'chapterList': r'$.chapters[*]',
        'chapterName': r'$.name',
        'chapterUrl': r'$.url',
      },
      'ruleContent': {'content': '@css:article@text'},
    };
    expect(ArcLegadoSource.inspect(source)!.compatible, isTrue);
    expect(
      ArcLegadoSource.inspect({...source, 'ruleToc': {}})!.compatible,
      isFalse,
    );
    expect(
      ArcLegadoSource.inspect({
        ...source,
        'bookSourceUrl': 'https://example.org:8443/',
      })!.compatible,
      isFalse,
    );
  });

  test(
    'known web novels and Chinese classics search without a remote query',
    () async {
      SharedPreferences.setMockInitialValues({
        'arc_reader_shuhaige_enabled': false,
        'arc_reader_source_enabled_www.d8zw.com': false,
        'arc_reader_source_enabled_www.suduguu.com': false,
      });
      final catalog = ArcCatalogSearch(const DemoNovelRepository());
      final web = await catalog.searchFilteredPage(
        '蠱真人',
        field: BookSearchField.title,
      );
      final book = web.items.singleWhere((book) => book.title == '蛊真人');
      expect(catalog.edition(book.id)?.download, isFalse);
      final classic = await catalog.searchFilteredPage(
        '西游记',
        field: BookSearchField.title,
      );
      expect(
        classic.items.where(
          (book) => catalog.edition(book.id)?.download == true,
        ),
        hasLength(2),
      );
    },
  );

  test(
    'built-in Shuhai searches three real novels, follows catalogs and reads chapters',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final source = arcShuhaigeSource();
        expect(source.compatible, isTrue);
        final provider = ArcLegadoLite(source);
        await Future.wait([
          for (final (title, author, minimum) in [
            ('诡秘之主', '爱潜水的乌贼', 1400),
            ('道诡异仙', '狐尾的笔', 1000),
            ('求魔', '耳根', 1600),
          ])
            () async {
              final matches = await provider.search(title);
              final book = matches.singleWhere(
                (item) => item.title == title && item.author.contains(author),
              );
              final chapters = await provider.chapters(book);
              expect(chapters.length, greaterThanOrEqualTo(minimum));
              for (final index in [
                0,
                chapters.length ~/ 2,
                chapters.length - 1,
              ]) {
                final text = await provider.content(chapters[index]);
                expect(text.length, greaterThan(180));
                expect(text, contains('\n\n'));
              }
              stdout.writeln(
                '$title: ${chapters.length} entries, 3 chapters checked',
              );
            }(),
        ]);
      }, _LiveHttpOverrides());
    },
    skip: Platform.environment['ARC_TEST_SHUHAIGE'] != '1',
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    'D8 and Sudu search, page complete chapters and reopen in the reader repository',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        await Future.wait([
          for (final (index, source) in [
            arcD8Source(),
            arcSuduSource(),
          ].indexed)
            () async {
              final hits = await ArcLegadoLite(source).search('道诡异仙');
              final hit = hits.singleWhere(
                (book) => book.title == '道诡异仙' && book.author == '狐尾的笔',
              );
              final novel = Novel(
                id: 805306370 + index,
                title: hit.title,
                author: hit.author,
                genre: source.name,
                summary: '',
                colors: const [Color(0xff586373), Color(0xff303948)],
              );
              await ArcOnlineRepository(preferences).register(novel, hit);
              final reader = ArcOnlineRepository(preferences);
              expect((await reader.find(novel.id))?.title, '道诡异仙');
              final chapters = await reader.chapters(novel.id);
              expect(chapters.length, greaterThan(1000));
              final body = await reader.chapterContent(
                novel.id,
                chapters.first,
              );
              expect(body.length, greaterThan(1500));
              expect(body, contains('李火旺'));
              stdout.writeln(
                '${source.name}: ${chapters.length} chapters, first chapter ${body.length} characters',
              );
            }(),
        ]);
      }, _LiveHttpOverrides());
    },
    skip: Platform.environment['ARC_TEST_MULTISOURCE'] != '1',
    timeout: const Timeout(Duration(minutes: 4)),
  );

  for (final (variable, title) in [
    ('ARC_TEST_WIKISOURCE_EPUB', '西遊記'),
    ('ARC_TEST_OPEN_FICTION_EPUB', '雪月'),
  ]) {
    final path = Platform.environment[variable];
    test(
      '$title downloads enter the actual local store and reopen offline',
      () async {
        final directory = await Directory.systemTemp.createTemp('arc-reader-');
        addTearDown(() => directory.delete(recursive: true));
        final store = LocalBookStore(directory);
        addTearDown(store.dispose);
        await store.load();
        final imported = await store.importFile('$title.epub', path!);
        expect(imported.title, contains(title));
        expect(imported.chapters.length, greaterThan(8));
        expect((await store.importFile('$title.epub', path)).id, imported.id);
        final reopened = LocalBookStore(directory);
        addTearDown(reopened.dispose);
        await reopened.load();
        final book = reopened.book(imported.id)!;
        final body = await reopened.chapterContent(book.id, book.chapters[7]);
        expect(body.trim().length, greaterThan(100));
      },
      skip: path == null ? 'Set $variable to an actual downloaded EPUB' : false,
    );
  }
}
