import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'arc_sources.dart';
import 'catalog.dart';
import 'legacy_wenku_repository.dart';

/// Keeps online shelf entries and reading history resolvable after relaunch.
class ArcOnlineRepository extends LegacyWenkuRepository {
  ArcOnlineRepository(this.preferences);

  final SharedPreferences preferences;
  final _directories = <int, Future<Map<int, ArcRuleChapter>>>{};
  static const _prefix = 'arc_reader_online_book_';

  Future<void> register(Novel novel, ArcRuleBook rule) async {
    final previous = ruleFor(novel.id);
    if (previous != null && previous.url != rule.url) {
      throw const FormatException('书籍编号冲突');
    }
    final saved = await preferences.setString(
      '$_prefix${novel.id}',
      jsonEncode({
        'book': novel.toSnapshot(),
        'url': rule.url.toString(),
        'source': rule.source.raw,
      }),
    );
    if (!saved) throw const FormatException('书源记录保存失败');
  }

  Map<String, dynamic>? _record(int id) {
    final value = preferences.getString('$_prefix$id');
    if (value == null) return null;
    try {
      return jsonDecode(value) as Map<String, dynamic>;
    } on FormatException {
      return null;
    }
  }

  ArcRuleBook? ruleFor(int id) {
    final record = _record(id);
    if (record == null) return null;
    final saved = Novel.fromSnapshot(record['book'] as Map<String, dynamic>);
    final stored = ArcLegadoSource.inspect(
      record['source'] as Map<String, dynamic>,
      enabled: true,
    );
    if (stored == null || !stored.compatible) return null;
    final source = ArcSourceRegistry.instance.sources
        .where((item) => item.id == stored.id)
        .firstOrNull;
    return ArcRuleBook(
      saved.title,
      saved.author,
      Uri.parse(record['url'] as String),
      source ?? stored,
    );
  }

  @override
  Future<Novel?> find(int id) async {
    final record = _record(id);
    if (record == null) return super.find(id);
    return Novel.fromSnapshot(record['book'] as Map<String, dynamic>);
  }

  @override
  Future<Novel> detail(Novel novel) async =>
      ruleFor(novel.id) == null ? super.detail(novel) : novel;

  Future<Map<int, ArcRuleChapter>> _directory(int id, ArcRuleBook book) {
    return _directories.putIfAbsent(id, () async {
      try {
        final list = await ArcLegadoLite(book.source).chapters(book);
        final result = <int, ArcRuleChapter>{
          for (final chapter in list) _chapterId(chapter.url): chapter,
        };
        if (result.isEmpty || result.length != list.length) {
          throw const FormatException('书源目录为空或有重复章节编号');
        }
        return result;
      } catch (_) {
        _directories.remove(id);
        rethrow;
      }
    });
  }

  static int _chapterId(Uri url) {
    final hash = sha256.convert(utf8.encode(url.toString())).bytes;
    return ((hash[0] & 0x3f) << 24 | hash[1] << 16 | hash[2] << 8 | hash[3]) +
        1;
  }

  @override
  Future<List<NovelChapter>> chapters(int id) async {
    final book = ruleFor(id);
    if (book == null) return super.chapters(id);
    final directory = await _directory(id, book);
    return [
      for (final entry in directory.entries)
        NovelChapter(entry.value.title, '', id: entry.key),
    ];
  }

  @override
  Future<String> chapterContent(int novelId, NovelChapter chapter) async {
    final book = ruleFor(novelId);
    if (book == null) return super.chapterContent(novelId, chapter);
    final entry = (await _directory(novelId, book))[chapter.id];
    if (entry == null) throw const FormatException('找不到本章的书源地址');
    return ArcLegadoLite(book.source).content(entry);
  }
}
