import 'package:flutter/cupertino.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'arc_chapter_downloads.dart';
import 'direct_file_import.dart';
import 'dock_layout.dart';
import 'feature_pages.dart';
import 'library_state.dart';
import 'local_book_importer.dart';
import 'offline_repository.dart';

class ArcDownloadImportPage extends StatelessWidget {
  const ArcDownloadImportPage({
    super.key,
    required this.repository,
    required this.library,
  });

  final OfflineNovelRepository? repository;
  final LibraryState library;

  Widget buildHeader(BuildContext context) =>
      const ArchiveMasthead(title: '下载导入', code: '03 / DOWNLOADS & IMPORT');

  @override
  Widget build(BuildContext context) {
    final books = repository?.local;
    if (books == null) {
      return const Center(child: AppText('本地书库不可用'));
    }
    return ListView(
      key: const PageStorageKey('download-import-tab'),
      padding: featurePadding(
        context,
      ).copyWith(bottom: DockLayout.scrollPaddingOf(context)),
      children: [
        FeatureEntry(
          key: const ValueKey('arc-download-center-entry'),
          title: '下载中心',
          subtitle: '查看总进度、章节明细和失败任务',
          icon: CupertinoIcons.cloud_download,
          onTap: () => pushNovelPage<void>(
            context,
            ArcChapterDownloadPage(
              books: books,
              library: library,
              repository: repository,
            ),
            reduceMotion: library.reduceMotion,
          ),
        ),
        const SizedBox(height: 14),
        LocalBookImportButton(books: books, library: library, asEntry: true),
        const SizedBox(height: 14),
        FeatureEntry(
          title: '链接导入',
          subtitle: '把 EPUB / TXT 文件直链加入书架',
          icon: CupertinoIcons.link,
          onTap: () => pushNovelPage<bool>(
            context,
            ArcLinkImportPage(books: books, library: library),
            reduceMotion: library.reduceMotion,
          ),
        ),
      ],
    );
  }
}
