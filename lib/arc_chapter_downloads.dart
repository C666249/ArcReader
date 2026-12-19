import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'arc_sources.dart';
import 'feature_pages.dart';
import 'library_state.dart';
import 'local_books.dart';
import 'offline_repository.dart';

class ArcChapterJob {
  ArcChapterJob({
    required this.id,
    required this.book,
    this.status = 'queued',
    this.completed = 0,
    this.error = '',
    this.format = 'epub',
    List<ArcRuleChapter>? chapters,
  }) : chapters = chapters ?? <ArcRuleChapter>[];
  final String id;
  final ArcRuleBook book;
  final List<ArcRuleChapter> chapters;
  String status;
  int completed;
  String error;
  String retryNotice = '';
  String format;
  int retryCount = 0;
  int activeWorkers = 0;
  int parallelLimit = 2;
  int failedChapters = 0;
  DateTime? nextRetryAt;
  int transferredBytes = 0;
  double speedBytesPerSecond = 0;
  DateTime? speedSampleAt;
  int speedSampleBytes = 0;
  String? finalTxt;
  String? finalEpub;

  int get count => chapters.length;
  double? get fraction => count == 0 ? null : completed / count;
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': book.title,
    'author': book.author,
    'url': book.url.toString(),
    'source': book.source.raw,
    'status': status == 'running' ? 'queued' : status,
    'completed': completed,
    'error': error,
    'format': format,
    'retryCount': retryCount,
    'nextRetryAt': nextRetryAt?.toIso8601String(),
    'chapters': [
      for (final c in chapters) {'title': c.title, 'url': c.url.toString()},
    ],
    'finalTxt': finalTxt,
    'finalEpub': finalEpub,
  };

  static ArcChapterJob? fromJson(dynamic raw) {
    if (raw is! Map || raw['source'] is! Map) return null;
    final source = ArcLegadoSource.inspect(
      Map<String, dynamic>.from(raw['source'] as Map),
      enabled: true,
    );
    final uri = Uri.tryParse(raw['url']?.toString() ?? '');
    if (source == null || uri == null || !source.compatible) return null;
    final book = ArcRuleBook(
      (raw['title'] ?? '').toString(),
      (raw['author'] ?? '').toString(),
      uri,
      source,
    );
    final items = <ArcRuleChapter>[];
    if (raw['chapters'] is List) {
      for (final item in raw['chapters'] as List) {
        if (item is! Map) continue;
        final chapterUri = Uri.tryParse((item['url'] ?? '').toString());
        if (chapterUri != null) {
          items.add(
            ArcRuleChapter((item['title'] ?? '').toString(), chapterUri),
          );
        }
      }
    }
    return ArcChapterJob(
        id: (raw['id'] ?? '').toString(),
        book: book,
        status: switch (raw['status']) {
          'queued' || 'running' || null => 'queued',
          'failed' => 'failed',
          'paused' when ((raw['error'] ?? '').toString().contains('HTTP 429') ||
              (raw['error'] ?? '').toString().contains('HTTP 502') ||
              (raw['error'] ?? '').toString().contains('书源限制批量访问') ||
              (raw['error'] ?? '').toString().contains('书源服务器暂时故障'))
              => 'waiting',
          final value => value.toString(),
        },
        completed: (raw['completed'] as num?)?.toInt() ?? 0,
        error: (raw['error'] ?? '').toString(),
        format: raw['format'] == 'txt' ? 'txt' : 'epub',
        chapters: items,
      )
      ..retryCount = (raw['retryCount'] as num?)?.toInt() ?? 0
      ..nextRetryAt = DateTime.tryParse((raw['nextRetryAt'] ?? '').toString())
      ..finalTxt = raw['finalTxt'] as String?
      ..finalEpub = raw['finalEpub'] as String?;
  }
}

/// One serial queue: bounded requests, chapter checkpoints, resumable after
/// app restart, no background service and no bypass of source permissions.
class ArcChapterQueue extends ChangeNotifier {
  ArcChapterQueue._();
  static final instance = ArcChapterQueue._();
  final jobs = <ArcChapterJob>[];
  Future<void>? _loading;
  final _active = <String>{};
  Future<void> _writes = Future<void>.value();
  static const key = 'arc_reader_chapter_jobs_v1';
  static const retryModeKey = 'arc_reader_retry_mode_v1';
  static const retryIntervalKey = 'arc_reader_retry_interval_v1';
  String retryMode = 'fixed';
  int fixedRetrySeconds = 30;
  final _retryTimers = <String, Timer>{};
  LocalBookStore? _books;
  LibraryState? _library;

  Future<void> load() => _loading ??= _restore();

  Future<void> restoreAndResume(
    LocalBookStore books,
    LibraryState library,
  ) async {
    _books = books;
    _library = library;
    await load();
    for (final job in jobs) {
      if (job.status == 'waiting') {
        _armRetry(job);
      }
    }
    _runNext();
  }

  Future<void> setRetryMode(String value) async {
    await load();
    retryMode = value == 'server' ? 'server' : 'fixed';
    ArcLegadoLite.configureDownloadRetry(retryMode, fixedRetrySeconds);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(retryModeKey, retryMode);
    notifyListeners();
  }

  Future<void> setFixedRetrySeconds(int value) async {
    await load();
    fixedRetrySeconds = value.clamp(5, 60).toInt();
    ArcLegadoLite.configureDownloadRetry(retryMode, fixedRetrySeconds);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(retryIntervalKey, fixedRetrySeconds);
    notifyListeners();
  }

  void _runNext() {
    if (_active.isNotEmpty || _books == null || _library == null) return;
    for (final job in jobs) {
      if (job.status == 'queued') {
        unawaited(start(job, _books!, _library!));
        return;
      }
    }
  }

  void _armRetry(ArcChapterJob job) {
    _retryTimers.remove(job.id)?.cancel();
    if (job.status != 'waiting') return;
    final until = job.nextRetryAt ?? DateTime.now();
    final remaining = until.difference(DateTime.now());
    final delay = remaining.isNegative ? Duration.zero : remaining;
    _retryTimers[job.id] = Timer(delay, () {
      _retryTimers.remove(job.id);
      if (job.status != 'waiting') return;
      job.status = 'queued';
      job.nextRetryAt = null;
      unawaited(_save().then((_) => _runNext()));
    });
  }

  Future<void> _scheduleRetry(ArcChapterJob job, Object cause) async {
    if (job.status == 'paused' || !jobs.contains(job)) return;
    job.retryCount = (job.retryCount + 1).clamp(1, 1000000).toInt();
    final seconds = retryMode == 'fixed'
        ? fixedRetrySeconds
        : (15 * (1 << (job.retryCount - 1).clamp(0, 4).toInt()))
              .clamp(15, 240).toInt();
    job.status = 'waiting';
    job.error = cause.toString();
    job.retryNotice = '等待自动重试（可立即重试）';
    job.nextRetryAt = DateTime.now().add(Duration(seconds: seconds));
    await _save();
    _armRetry(job);
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    retryMode = prefs.getString(retryModeKey) == 'server' ? 'server' : 'fixed';
    fixedRetrySeconds = (prefs.getInt(retryIntervalKey) ?? 30).clamp(5, 60).toInt();
    ArcLegadoLite.configureDownloadRetry(retryMode, fixedRetrySeconds);
    try {
      final data = jsonDecode(prefs.getString(key) ?? '[]');
      if (data is List) {
        for (final item in data) {
          final job = ArcChapterJob.fromJson(item);
          if (job != null && jobs.length < 40) jobs.add(job);
        }
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    notifyListeners();
    final snapshot = jsonEncode(jobs.map((j) => j.toJson()).toList());
    _writes = _writes.catchError((Object _) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, snapshot);
    });
    await _writes;
  }

  String _id(ArcRuleBook book) => sha1
      .convert(utf8.encode('${book.source.website}|${book.url}'))
      .toString();

  Future<ArcChapterJob> queue(
    ArcRuleBook book,
    LocalBookStore books,
    LibraryState library, {
    String format = 'epub',
  }) async {
    await load();
    final id = _id(book);
    ArcChapterJob job = jobs.firstWhere(
      (j) => j.id == id,
      orElse: () {
        final item = ArcChapterJob(id: id, book: book);
        jobs.insert(0, item);
        return item;
      },
    );
    if (job.status == 'complete' || _active.contains(job.id)) return job;
    _books = books;
    _library = library;
    _retryTimers.remove(job.id)?.cancel();
    job.format = format == 'txt' ? 'txt' : 'epub';
    job.status = 'queued';
    job.nextRetryAt = null;
    job.retryCount = 0;
    job.error = '';
    await _save();
    _runNext();
    return job;
  }

  Future<Directory> _folder(String id) async {
    final parent = await getApplicationSupportDirectory();
    return Directory('${parent.path}/arc_chapters/$id')
      ..createSync(recursive: true);
  }

  Future<void> start(
    ArcChapterJob job,
    LocalBookStore books,
    LibraryState library,
  ) async {
    if (_active.isNotEmpty ||
        job.status == 'running' ||
        job.status == 'complete')
      return;
    _books = books;
    _library = library;
    _active.add(job.id);
    job.status = 'running';
    job.error = '';
    job.retryNotice = '';
    try {
      await _save();
      job.speedBytesPerSecond = 0;
      job.speedSampleAt = null;
      job.speedSampleBytes = 0;
      final provider = ArcLegadoLite(job.book.source, onBytes: (size) {
        job.transferredBytes += size;
        job.speedSampleBytes += size;
        final now = DateTime.now();
        final previous = job.speedSampleAt;
        if (previous == null) {
          job.speedSampleAt = now;
        } else {
          final elapsed = now.difference(previous).inMilliseconds;
          if (elapsed >= 500) {
            job.speedBytesPerSecond = job.speedSampleBytes * 1000 / elapsed;
            job.speedSampleBytes = 0;
            job.speedSampleAt = now;
            notifyListeners();
          }
        }
      });
      if (job.chapters.isEmpty) {
        final chapters = await provider.chapters(job.book);
        if (chapters.isEmpty) throw const FormatException('无法获得章节目录');
        if (chapters.length > 3000) {
          throw const FormatException('章节超过 3000，请使用分卷方式下载');
        }
        job.chapters.addAll(chapters);
        await _save();
      }
      final folder = await _folder(job.id);
      // Resume from committed chapter files. Adaptive bounded workers share
      // the original per-host request gate and honor source cooldowns.
      File chapterFile(int i) =>
          File('${folder.path}/c${i.toString().padLeft(5, '0')}.txt');
      final ready = List<bool>.filled(job.count, false);
      var already = 0;
      for (var i = 0; i < job.count; i++) {
        final part = chapterFile(i);
        if (await part.exists() && await part.length() >= 20) {
          ready[i] = true;
          already++;
        }
      }
      job.completed = already;
      await _save();
      var nextIndex = 0;
      var sinceCheckpoint = 0;
      final failures = <int, Object>{};
      Object? storageFailure;
      var healthy = 0;
      job.failedChapters = 0;
      job.parallelLimit = 2;
      job.activeWorkers = 0;
      void reduceConcurrency() {
        healthy = 0;
        job.parallelLimit = (job.parallelLimit ~/ 2).clamp(1, 10).toInt();
      }
      bool canContinue() => job.status == 'running' && jobs.contains(job);
      Future<void> downloadChapter(int i) async {
        try {
          if (!canContinue()) return;
          String? data;
          Object? lastError;
          for (var retry = 0; retry < 5; retry++) {
            if (!canContinue()) return;
            try {
              data = await provider.content(job.chapters[i]);
              job.retryNotice = '';
              break;
            } catch (e) {
              lastError = e;
              final message = e.toString();
              final limited = message.contains('HTTP 429');
              final recoverable = limited ||
                  message.contains('HTTP 500') ||
                  message.contains('HTTP 502') ||
                  message.contains('HTTP 503') ||
                  message.contains('HTTP 504') ||
                  e is SocketException || e is TimeoutException;
              if (recoverable) reduceConcurrency();
              if (!recoverable || retry == 4) break;
              job.retryNotice = limited
                  ? '书源限流（HTTP 429），正在按站点要求冷却重试'
                  : '书源暂时不可用，自动重试中（已有章节已保存）';
              notifyListeners();
              // The shared host gate enforces the actual Retry-After.
              await Future<void>.delayed(
                Duration(seconds: limited ? 3 : 2 + retry * 3),
              );
            }
          }
          if (!canContinue()) return;
          if (data == null) {
            failures[i] = lastError ?? const FormatException('空响应');
            job.failedChapters = failures.length;
            notifyListeners();
            return;
          }
          if (data.trim().length < 20) {
            failures[i] = const FormatException('章节正文过短');
            job.failedChapters = failures.length;
            notifyListeners();
            return;
          }
          // The temporary file is never treated as a completed chapter.
          final part = chapterFile(i);
          final temporary = File('${part.path}.partial');
          await temporary.writeAsString(data, encoding: utf8, flush: true);
          await temporary.rename(part.path);
          ready[i] = true;
          job.completed++;
          healthy++;
          if (healthy >= 12 && job.parallelLimit < 10) {
            job.parallelLimit = (job.parallelLimit + 2).clamp(1, 10).toInt();
            healthy = 0;
          }
          notifyListeners();
          sinceCheckpoint++;
          if (sinceCheckpoint >= 8) {
            sinceCheckpoint = 0;
            await _save();
          }
        } catch (e) {
          storageFailure ??= e;
        }
      }
      final inFlight = <Future<void>>{};
      while (canContinue() && storageFailure == null && nextIndex < job.count) {
        while (canContinue() && storageFailure == null &&
            inFlight.length < job.parallelLimit && nextIndex < job.count) {
          final i = nextIndex++;
          if (ready[i]) continue;
          late final Future<void> task;
          task = downloadChapter(i).whenComplete(() {
            inFlight.remove(task);
            job.activeWorkers = inFlight.length;
          });
          inFlight.add(task);
          job.activeWorkers = inFlight.length;
        }
        if (inFlight.isNotEmpty) await Future.any<void>(inFlight);
      }
      await Future.wait<void>(inFlight.toList());
      job.activeWorkers = 0;
      await _save();
      if (storageFailure != null && canContinue()) throw storageFailure!;
      if (failures.isNotEmpty && canContinue()) {
        final first = failures.entries.first;
        throw FormatException('剩余 ${failures.length} 章未完成，第${first.key + 1}章：${first.value}（已保存其他章节）');
      }
      if (!canContinue()) {
        await _save();
        return;
      }
      if (job.completed != job.count) {
        throw const FormatException('未完成全部章节');
      }
      final base = job.book.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final title = base.isEmpty
          ? '在线书籍'
          : base.length > 65
          ? base.substring(0, 65)
          : base;
      final txt = File('${folder.path}/$title.txt');
      final epub = File('${folder.path}/$title.epub');
      final sink = txt.openWrite(encoding: utf8);
      sink.writeln(job.book.title);
      sink.writeln('作者：${job.book.author}');
      sink.writeln();
      var total = 0;
      final entries = <String>[];
      try {
        for (var i = 0; i < job.chapters.length; i++) {
          final path = File(
            '${folder.path}/c${i.toString().padLeft(5, '0')}.txt',
          );
          final text = await path.readAsString(encoding: utf8);
          total += utf8.encode(text).length;
          if (total > 45 * 1024 * 1024) {
            throw const FormatException('正文超过 45MB，请分卷保存');
          }
          sink.writeln(job.chapters[i].title);
          sink.writeln(text);
          sink.writeln();
          entries.add(text);
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
      await ArcEpubWriter.write(
        epub,
        job.book.title,
        job.book.author,
        job.chapters.map((e) => e.title).toList(),
        entries,
      );
      job.finalTxt = txt.path;
      job.finalEpub = epub.path;
      final useText = job.format == 'txt';
      final novel = await books.importFile(
        '$title.${useText ? 'txt' : 'epub'}',
        useText ? txt.path : epub.path,
      );
      await library.setLocalBookHidden(novel.id, false);
      job.status = 'complete';
      job.error = '';
      job.nextRetryAt = null;
      job.retryCount = 0;
      await _save();
    } catch (e) {
      if (job.status != 'paused' && jobs.contains(job)) {
        final message = e.toString();
        if (message.contains('超过 3000') || message.contains('超过 45MB') ||
            e is FileSystemException) {
          job.status = 'failed';
          job.error = message;
          job.nextRetryAt = null;
          await _save();
        } else {
          await _scheduleRetry(job, e);
        }
      }
    } finally {
      job.activeWorkers = 0;
      _active.remove(job.id);
      notifyListeners();
      _runNext();
    }
  }

  Future<void> resume(
    ArcChapterJob job,
    LocalBookStore books,
    LibraryState library,
  ) async {
    if (job.status == 'complete' || job.status == 'running') return;
    _books = books;
    _library = library;
    _retryTimers.remove(job.id)?.cancel();
    job.status = 'queued';
    job.nextRetryAt = null;
    job.error = '';
    job.retryNotice = '';
    await _save();
    _runNext();
  }

  Future<void> pause(ArcChapterJob job) async {
    if (job.status == 'running' || job.status == 'queued' ||
        job.status == 'waiting') {
      _retryTimers.remove(job.id)?.cancel();
      job.status = 'paused';
      job.nextRetryAt = null;
      job.retryNotice = '';
      await _save();
    }
  }

  Future<void> remove(ArcChapterJob job) async {
    _retryTimers.remove(job.id)?.cancel();
    if (_active.contains(job.id)) await pause(job);
    jobs.remove(job);
    await _save();
    _runNext();
  }
}

class ArcEpubWriter {
  static String _xml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static Future<void> write(
    File file,
    String title,
    String author,
    List<String> headings,
    List<String> texts,
  ) async {
    if (headings.length != texts.length || headings.isEmpty) {
      throw const FormatException('EPUB 章节不完整');
    }
    final zip = Archive();
    final mime = utf8.encode('application/epub+zip');
    zip.addFile(ArchiveFile.noCompress('mimetype', mime.length, mime));
    void add(String name, String content) {
      final bytes = utf8.encode(content);
      zip.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add('META-INF/container.xml', '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OEBPS/content.opf"
media-type="application/oebps-package+xml"/></rootfiles></container>''');
    final manifests = <String>[];
    final spine = <String>[];
    final links = <String>[];
    for (var i = 0; i < headings.length; i++) {
      final id = 'c${i + 1}';
      final name = 'chapters/$id.xhtml';
      final text = _xml(texts[i])
          .replaceAll('\r\n', '\n')
          .split('\n')
          .where((line) => line.trim().isNotEmpty)
          .map((line) => '<p>$line</p>')
          .join('\n');
      add('OEBPS/$name', '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
<head><title>${_xml(headings[i])}</title>
<meta charset="UTF-8"/></head>
<body><h2>${_xml(headings[i])}</h2>$text</body></html>''');
      manifests.add(
        '<item id="$id" href="$name" media-type="application/xhtml+xml"/>',
      );
      spine.add('<itemref idref="$id"/>');
      links.add('<li><a href="$name">${_xml(headings[i])}</a></li>');
    }
    add('OEBPS/nav.xhtml', '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>目录</title></head><body><nav epub:type="toc" id="toc">
<ol>${links.join()}</ol></nav></body></html>''');
    final date =
        DateTime.now().toUtc().toIso8601String().split('.').first + 'Z';
    add('OEBPS/content.opf', '''<?xml version="1.0" encoding="UTF-8"?>
<package version="3.0" unique-identifier="bookid"
xmlns="http://www.idpf.org/2007/opf">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="bookid">urn:arc-reader:${DateTime.now().microsecondsSinceEpoch}</dc:identifier>
<dc:title>${_xml(title)}</dc:title><dc:creator>${_xml(author)}</dc:creator>
<dc:language>zh</dc:language>
<meta property="dcterms:modified">$date</meta>
</metadata><manifest>
<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
${manifests.join()}</manifest><spine>${spine.join()}</spine>
</package>''');
    final bytes = ZipEncoder().encode(zip);
    await file.writeAsBytes(bytes, flush: true);
  }
}

class ArcChapterDownloadPage extends StatefulWidget {
  const ArcChapterDownloadPage({
    super.key,
    required this.books,
    required this.library,
    this.repository,
  });
  final LocalBookStore books;
  final LibraryState library;
  final OfflineNovelRepository? repository;
  @override
  State<ArcChapterDownloadPage> createState() => _ArcChapterDownloadPageState();
}

class _ArcChapterDownloadPageState extends State<ArcChapterDownloadPage> {
  final queue = ArcChapterQueue.instance;
  final _retryEntryKey = GlobalKey();
  Timer? ticker;
  @override
  void initState() {
    super.initState();
    unawaited(queue.load());
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }
  @override
  void dispose() {
    ticker?.cancel();
    super.dispose();
  }

  Future<void> _export(ArcChapterJob job, bool epub) async {
    final path = epub ? job.finalEpub : job.finalTxt;
    if (path == null) return;
    try {
      final bytes = await File(path).readAsBytes();
      await FilePicker.platform.saveFile(
        dialogTitle: '导出电子书',
        fileName: '${job.book.title}.${epub ? 'epub' : 'txt'}',
        bytes: bytes,
      );
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('导出失败：$e')));
    }
  }

  String _formatBytes(num bytes) {
    if (bytes >= 1024 * 1024) return (bytes / 1048576).toStringAsFixed(2) + ' MB';
    if (bytes >= 1024) return (bytes / 1024).toStringAsFixed(1) + ' KB';
    return bytes.toInt().toString() + ' B';
  }

  String _jobSpeed(ArcChapterJob job) {
    final last = job.speedSampleAt;
    final stalled = last == null ||
        DateTime.now().difference(last) > const Duration(seconds: 3);
    final current = stalled ? 0 : job.speedBytesPerSecond;
    return '速度 ' + _formatBytes(current) + '/s · 已接收 ' +
        _formatBytes(job.transferredBytes) +
        ' · 并发 ${job.activeWorkers}/${job.parallelLimit}' +
        (job.failedChapters == 0 ? '' : ' · 待补 ${job.failedChapters} 章');
  }

  String _status(ArcChapterJob job) => switch (job.status) {
    'queued' => '等待下载',
    'running' =>
      job.count == 0
          ? '正在获取目录'
          : job.completed >= job.count
          ? '正在生成电子书并导入'
          : '下载中',
    'paused' => '已暂停',
    'waiting' => '等待自动重试',
    'complete' => '已导入书架',
    'failed' => '下载失败',
    _ => '等待继续',
  };

  Future<void> _openRetrySettings() async {
    final anchor = _retryEntryKey.currentContext;
    if (anchor == null || !mounted) return;
    // Morph from the download settings control itself. The overlay belongs
    // to the existing native glass menu system; no independent dialog/sheet.
    await showGlassMenu<void>(
      context: anchor,
      reduceMotion: widget.library.reduceMotion,
      preferBelow: true,
      builder: (_) => AnimatedBuilder(
        animation: queue,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(14, 12, 12, 8),
              child: AppText(
                '失败后自动重试',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            GlassMenuItem(
              icon: CupertinoIcons.time,
              label: '服务器退避',
              selected: queue.retryMode == 'server',
              onPressed: () => unawaited(queue.setRetryMode('server')),
            ),
            GlassMenuItem(
              icon: CupertinoIcons.slider_horizontal_3,
              order: 1,
              label: '固定间隔',
              selected: queue.retryMode == 'fixed',
              onPressed: () => unawaited(queue.setRetryMode('fixed')),
            ),
            if (queue.retryMode == 'fixed')
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppText(
                      '每隔 ${queue.fixedRetrySeconds} 秒',
                      style: const TextStyle(fontSize: 13),
                    ),
                    Slider(
                      value: queue.fixedRetrySeconds.toDouble(),
                      min: 5,
                      max: 60,
                      divisions: 11,
                      label: '${queue.fixedRetrySeconds} 秒',
                      onChanged: (v) => unawaited(
                        queue.setFixedRetrySeconds(v.round()),
                      ),
                    ),
                  ],
                ),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(14, 8, 14, 12),
              child: AppText(
                '只在失败后等待，正常下载速度不变。限流时遵守 Retry-After。',
                style: TextStyle(fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _retryEntry() => GlassMenuAnchor(
    child: KeyedSubtree(
      key: _retryEntryKey,
      child: GlassIconButton(
        key: const ValueKey('arc-download-retry-entry'),
        icon: CupertinoIcons.slider_horizontal_3,
        // Accessible name remains, without any redundant on-screen text.
        label: '重试设置',
        onPressed: _openRetrySettings,
      ),
    ),
  );

  String _countdown(ArcChapterJob job) {
    final until = job.nextRetryAt;
    if (until == null) return '即将重试';
    final seconds = until.difference(DateTime.now()).inSeconds;
    return seconds <= 0 ? '即将重试' : '${seconds + 1} 秒后自动重试';
  }

  @override
  Widget build(BuildContext context) => ArchiveFeaturePage(
    title: '下载中心',
    code: 'DOWNLOADS / ACTIVITY',
    child: AnimatedBuilder(
      animation: Listenable.merge([queue, widget.repository]),
      builder: (context, _) {
        final cacheJobs = widget.repository?.jobs ?? const <ChapterDownload>[];
        final completed =
            queue.jobs.fold(0, (n, job) => n + job.completed) +
            cacheJobs.fold(0, (n, job) => n + job.completed);
        final total =
            queue.jobs.fold(0, (n, job) => n + job.count) +
            cacheJobs.fold(0, (n, job) => n + job.total);
        final tasks = queue.jobs.length + cacheJobs.length;
        final done =
            queue.jobs.where((job) => job.status == 'complete').length +
            cacheJobs
                .where((job) => job.phase == DownloadPhase.completed)
                .length;
        final pending =
            queue.jobs.where((job) => job.count == 0).length +
            cacheJobs.where((job) => job.total == 0).length;
        return ListView(
          padding: featurePadding(context),
          children: [
            ContentPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const AppText(
                        '总进度',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      _retryEntry(),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: total == 0 ? 0 : (completed / total).clamp(0.0, 1.0),
                  ),
                  const SizedBox(height: 8),
                  AppText('已完成 $done / $tasks 个任务 · $completed / $total 章'),
                  if (pending > 0) AppText('$pending 个任务的目录条数尚未确认'),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (tasks == 0) const AppText('还没有下载任务'),
            for (final job in queue.jobs)
              _downloadCard(
                title: job.book.title,
                status: '${job.book.source.name} · ${_status(job)} · ${job.format.toUpperCase()}',
                progress: job.fraction,
                details: job.count == 0
                    ? '等待目录'
                    : '${job.completed} / ${job.count} 章',
                error: job.error,
                notice: job.status == 'waiting'
                    ? '${_countdown(job)} · ${job.retryNotice}'
                    : job.retryNotice,
                speed: job.status == 'running' ? _jobSpeed(job) : null,
                actions: [
                  if (job.status == 'running' || job.status == 'queued')
                    TextButton(
                      onPressed: () => queue.pause(job),
                      child: const Text('暂停'),
                    ),
                  if (job.status == 'paused' || job.status == 'failed' ||
                      job.status == 'waiting')
                    TextButton(
                      onPressed: () =>
                          queue.resume(job, widget.books, widget.library),
                      child: Text(job.status == 'waiting'
                          ? '立即重试' : '继续'),
                    ),
                  if (job.status == 'complete') ...[
                    TextButton(
                      onPressed: () => _export(job, true),
                      child: const Text('导出 EPUB'),
                    ),
                    TextButton(
                      onPressed: () => _export(job, false),
                      child: const Text('导出 TXT'),
                    ),
                  ],
                  if (job.status != 'running')
                    TextButton(
                      onPressed: () => queue.remove(job),
                      child: const Text('移除任务'),
                    ),
                ],
              ),
            for (final job in cacheJobs)
              _downloadCard(
                title: job.novel.title,
                status: '离线缓存 · ${job.label}',
                progress: job.total == 0
                    ? null
                    : (job.completed / job.total).clamp(0.0, 1.0),
                details: job.total == 0
                    ? '等待目录'
                    : '${job.completed} / ${job.total} 章',
                actions: [
                  if (job.active)
                    TextButton(
                      onPressed: () => widget.repository!.cancel(job.novel.id),
                      child: const Text('暂停'),
                    )
                  else if (job.phase != DownloadPhase.completed)
                    TextButton(
                      onPressed: () => widget.repository!.retry(job.novel.id),
                      child: const Text('继续／重试'),
                    ),
                ],
              ),
          ],
        );
      },
    ),
  );

  Widget _downloadCard({
    required String title,
    required String status,
    required double? progress,
    required String details,
    required List<Widget> actions,
    String error = '',
    String notice = '',
    String? speed,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: ContentPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppText(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          AppText('$status · $details'),
          if (speed != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: AppText(speed, style: const TextStyle(fontSize: 12)),
            ),
          const SizedBox(height: 10),
          LinearProgressIndicator(value: progress ?? 0),
          if (notice.isNotEmpty)
            AppText(
              notice,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          if (error.isNotEmpty)
            AppText(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          Wrap(spacing: 8, children: actions),
        ],
      ),
    ),
  );
}

class ArcRuleBookPage extends StatefulWidget {
  const ArcRuleBookPage({
    super.key,
    required this.book,
    required this.books,
    required this.library,
  });
  final ArcRuleBook book;
  final LocalBookStore books;
  final LibraryState library;
  @override
  State<ArcRuleBookPage> createState() => _ArcRuleBookPageState();
}

class _ArcRuleBookPageState extends State<ArcRuleBookPage> {
  late final Future<List<ArcRuleChapter>> toc = ArcLegadoLite(
    widget.book.source,
  ).chapters(widget.book);

  void _download() async {
    final format = await showGlassMenu<String>(
      context: context,
      reduceMotion: widget.library.reduceMotion,
      builder: (menu) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassMenuItem(
            label: 'EPUB · 推荐，保留章节排版',
            onPressed: () => Navigator.pop(menu, 'epub'),
          ),
          GlassMenuItem(
            order: 1,
            label: 'TXT · 兼容纯文本',
            onPressed: () => Navigator.pop(menu, 'txt'),
          ),
        ],
      ),
    );
    if (!mounted || format == null) return;
    await ArcChapterQueue.instance.queue(
      widget.book,
      widget.books,
      widget.library,
      format: format,
    );
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ArcChapterDownloadPage(
          books: widget.books,
          library: widget.library,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.book.title),
      actions: [
        IconButton(
          tooltip: '下载管理',
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => ArcChapterDownloadPage(
                books: widget.books,
                library: widget.library,
              ),
            ),
          ),
          icon: const Icon(CupertinoIcons.arrow_down_circle),
        ),
      ],
    ),
    body: FutureBuilder<List<ArcRuleChapter>>(
      future: toc,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return Center(child: Text('目录读取失败：${snapshot.error}'));
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final chapters = snapshot.data!;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: FilledButton.icon(
                onPressed: chapters.isEmpty ? null : _download,
                icon: const Icon(CupertinoIcons.arrow_down_to_line),
                label: const Text('整本下载并加入书架'),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: chapters.length,
                itemBuilder: (context, index) => ListTile(
                  title: Text(chapters[index].title),
                  trailing: const Icon(CupertinoIcons.chevron_right, size: 15),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => ArcRuleChapterPreviewPage(
                        chapter: chapters[index],
                        book: widget.book,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class ArcRuleChapterPreviewPage extends StatefulWidget {
  const ArcRuleChapterPreviewPage({
    super.key,
    required this.chapter,
    required this.book,
  });
  final ArcRuleBook book;
  final ArcRuleChapter chapter;
  @override
  State<ArcRuleChapterPreviewPage> createState() =>
      _ArcRuleChapterPreviewPageState();
}

class _ArcRuleChapterPreviewPageState extends State<ArcRuleChapterPreviewPage> {
  late final Future<String> body = ArcLegadoLite(
    widget.book.source,
  ).content(widget.chapter);
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.chapter.title)),
    body: FutureBuilder<String>(
      future: body,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return Center(child: Text('正文获取失败：${snapshot.error}'));
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        return ListView(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 50),
          children: [
            Text(
              widget.chapter.title,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 24),
            Text(
              snapshot.data!,
              style: const TextStyle(fontSize: 18, height: 1.8),
            ),
          ],
        );
      },
    ),
  );
}
