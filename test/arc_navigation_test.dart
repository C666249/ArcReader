import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wenku8_flutter/app_ui.dart';
import 'package:wenku8_flutter/catalog.dart';
import 'package:wenku8_flutter/library_state.dart';
import 'package:wenku8_flutter/local_books.dart';
import 'package:wenku8_flutter/offline_cache.dart';
import 'package:wenku8_flutter/offline_repository.dart';
import 'package:wenku8_flutter/pages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late LocalBookStore books;
  late OfflineCacheStore cache;
  late OfflineNovelRepository repository;
  late LibraryState state;
  const online = Novel(
    id: 805306388,
    title: '在线收藏测试书',
    author: '测试作者',
    genre: '书源',
    summary: '',
    colors: [Color(0xff586373), Color(0xff303948)],
  );

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'combinedShelf': false});
    root = await Directory.systemTemp.createTemp('arc-v22-navigation-');
    books = LocalBookStore(Directory('${root.path}/books'));
    cache = OfflineCacheStore(Directory('${root.path}/cache'));
    repository = OfflineNovelRepository(
      remote: const DemoNovelRepository(),
      cache: cache,
      local: books,
    );
    state = await LibraryState.load();
    await books.load();
    await cache.load();
    final file = File('${root.path}/本地测试书.txt');
    await file.writeAsString(r'第一章 开始');
    await file.writeAsString('\n\n这里是书架批量管理测试的正文。', mode: FileMode.append);
    await books.importFile('本地测试书.txt', file.path);
    await state.setShelfMembership(online.id, true, novel: online);
  });

  tearDownAll(() async {
    state.dispose();
    repository.dispose();
    books.dispose();
    cache.dispose();
    await root.delete(recursive: true);
  });

  testWidgets(
    'download center and mixed shelf batch are available from the new navigation',
    (tester) async {
      tester.view.physicalSize = const Size(400, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: novelTheme(Brightness.light),
          home: HomeShell(state: state, repository: repository),
        ),
      );
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('发现'), findsNothing);
      expect(find.byKey(const ValueKey('shelf-import-book')), findsNothing);
      expect(find.byKey(const ValueKey('shelf-manage-books')), findsOneWidget);
      await tester.tap(find.text('下载'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('arc-local-import-entry')),
        findsOneWidget,
      );
      await tester.tap(find.text('下载中心'));
      await tester.pumpAndSettle();
      expect(find.text('总进度'), findsOneWidget);
      expect(find.text('重试设置'), findsNothing);
      expect(find.text('失败后自动重试'), findsNothing);
      expect(find.text('还没有下载任务'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('arc-download-retry-entry')));
      await tester.pumpAndSettle();
      expect(find.text('服务器退避'), findsOneWidget);
      expect(find.text('固定间隔'), findsOneWidget);
      expect(find.text('失败后自动重试'), findsOneWidget);
      await tester.tapAt(const Offset(12, 260));
      await tester.pumpAndSettle();
      expect(find.text('服务器退避'), findsNothing);
      Navigator.of(tester.element(find.text('总进度'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('书架'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('shelf-manage-books')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('local-batch-book-805306388')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('local-batch-book-${books.books.single.id}')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('local-batch-all')));
      await tester.pumpAndSettle();
      expect(find.text('2 本 · 已选 2 本'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('local-batch-remove')));
      await tester.pumpAndSettle();
      expect(find.text('从书架移除 2 本书？'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('确认移除'));
        await Future<void>.delayed(const Duration(milliseconds: 650));
      });
      await tester.pumpAndSettle();
      for (
        var attempt = 0;
        attempt < 8 && state.contains(online.id);
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(state.contains(online.id), isFalse);
      expect(books.books, isEmpty);
    },
  );
}
