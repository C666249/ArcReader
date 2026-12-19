import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'arc_chapter_downloads.dart';
import 'arc_sources.dart';
import 'direct_file_import.dart';
import 'bookmark_library_page.dart';
import 'reading_statistics_page.dart';
import 'catalog.dart';
import 'dock_layout.dart';
import 'feature_pages.dart';
import 'library_state.dart';
import 'offline_repository.dart';
import 'pages.dart' show SettingsPage;
import 'ui_notifiers.dart';
import 'updates/app_updates.dart';
import 'updates/update_page.dart';

class MyPage extends StatelessWidget {
  const MyPage({
    super.key,
    required this.state,
    required this.repository,
    this.showHeader = true,
  });
  final LibraryState state;
  final NovelRepository repository;
  final bool showHeader;

  Widget buildHeader(BuildContext context) => const Align(
    alignment: Alignment.centerLeft,
    child: ArchiveMasthead(title: '我的', code: '04 / PERSONAL ARCHIVE'),
  );

  @override
  Widget build(BuildContext context) {
    final updates = AppUpdatesScope.maybeOf(context);
    return GlassHeaderLayout(
      showHeader: showHeader,
      header: buildHeader(context),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            key: const PageStorageKey('my-page'),
            padding: featurePadding(
              context,
            ).copyWith(bottom: DockLayout.scrollPaddingOf(context)),
            children: [
              FeatureEntry(
                key: const ValueKey('arc-book-sources'),
                title: '书源管理',
                subtitle: '导入 Legado JSON，测试搜索、目录和正文',
                icon: CupertinoIcons.globe,
                onTap: () => pushNovelPage<void>(
                  context,
                  const ArcSourceManagerPage(),
                  reduceMotion: state.reduceMotion,
                ),
              ),
              const SizedBox(height: 14),
              if (repository is OfflineNovelRepository &&
                  (repository as OfflineNovelRepository).local != null) ...[
                FeatureEntry(
                  key: const ValueKey('arc-downloads'),
                  title: '下载中心',
                  subtitle: '暂停、续传和导出整本书籍',
                  icon: CupertinoIcons.cloud_download,
                  onTap: () => pushNovelPage<void>(
                    context,
                    ArcChapterDownloadPage(
                      books: (repository as OfflineNovelRepository).local!,
                      library: state,
                      repository: repository as OfflineNovelRepository,
                    ),
                    reduceMotion: state.reduceMotion,
                  ),
                ),
                const SizedBox(height: 14),
                FeatureEntry(
                  key: const ValueKey('arc-import-link'),
                  title: '链接导入',
                  subtitle: '把 EPUB / TXT 文件直链加入书架',
                  icon: CupertinoIcons.link,
                  onTap: () => pushNovelPage<bool>(
                    context,
                    ArcLinkImportPage(
                      books: (repository as OfflineNovelRepository).local!,
                      library: state,
                    ),
                    reduceMotion: state.reduceMotion,
                  ),
                ),
                const SizedBox(height: 14),
              ],
              FeatureEntry(
                key: const ValueKey('my-statistics'),
                title: '统计',
                subtitle: '阅读记录、藏书与书签',
                icon: CupertinoIcons.chart_bar,
                onTap: () => pushNovelPage<void>(
                  context,
                  ReadingStatisticsPage(state: state, repository: repository),
                  reduceMotion: state.reduceMotion,
                ),
              ),
              const SizedBox(height: 14),
              ActiveListenableBuilder(
                listenable: state.bookmarkChanges,
                builder: (context) {
                  final count = libraryBookmarks(
                    state,
                    books: repository is OfflineNovelRepository
                        ? (repository as OfflineNovelRepository).local
                        : null,
                  ).length;
                  return FeatureEntry(
                    key: const ValueKey('my-bookmarks'),
                    title: '书签',
                    subtitle: count == 0 ? '收藏喜欢的句子与阅读位置' : '$count 条书签与摘录',
                    icon: CupertinoIcons.bookmark,
                    onTap: () => pushNovelPage<void>(
                      context,
                      BookmarkLibraryPage(state: state, repository: repository),
                      reduceMotion: state.reduceMotion,
                    ),
                  );
                },
              ),
              const SizedBox(height: 14),
              FeatureEntry(
                key: const ValueKey('my-settings'),
                title: '设置',
                subtitle: '阅读、外观、性能与本地数据',
                icon: CupertinoIcons.settings,
                onTap: () => pushNovelPage<void>(
                  context,
                  ArchiveFeaturePage(
                    title: '设置',
                    code: 'SYSTEM / PREFERENCES',
                    child: SettingsPage(
                      state: state,
                      repository: repository,
                      showHeader: false,
                    ),
                  ),
                  reduceMotion: state.reduceMotion,
                ),
              ),
              const SizedBox(height: 14),
              FeatureEntry(
                key: const ValueKey('my-about'),
                title: '关于',
                subtitle:
                    '版本 ${updates?.installed?.version ?? currentAppVersion}${updates?.available == true ? ' · 有新版本' : ''}',
                icon: CupertinoIcons.info_circle,
                onTap: () => pushNovelPage<void>(
                  context,
                  AppUpdatePage(updates: updates),
                  reduceMotion: state.reduceMotion,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
