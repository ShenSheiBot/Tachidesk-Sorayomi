import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tachidesk_sorayomi/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/domain/chapter_batch/chapter_batch_model.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/navigation/reader_session.dart';

MangaDto readerTestManga() => MangaDto.fromJson({
      '__typename': 'MangaType',
      'id': 1,
      'title': 'Fixture',
      'url': '',
      'downloadCount': 0,
      'genre': <String>[],
      'inLibrary': true,
      'inLibraryAt': '0',
      'initialized': true,
      'meta': <Object>[],
      'sourceId': '1',
      'status': 'ONGOING',
      'unreadCount': 1,
      'updateStrategy': 'ALWAYS_UPDATE',
    });

ChapterDto readerTestChapter(
  int id, {
  int pageCount = 10,
  int lastPageRead = 0,
  bool isRead = false,
}) =>
    ChapterDto(
      id: id,
      mangaId: 1,
      name: 'Chapter $id',
      chapterNumber: id.toDouble(),
      fetchedAt: '0',
      isBookmarked: false,
      isDownloaded: false,
      isRead: isRead,
      lastPageRead: lastPageRead,
      lastReadAt: '0',
      pageCount: pageCount,
      sourceOrder: id,
      uploadDate: '0',
      url: '',
      meta: [],
    );

List<String> readerTestPages(int chapterId, int count) =>
    List.generate(count, (i) => '/chapter-$chapterId/page-$i.png');

/// Server side of a [ReaderSession]: page lists per chapter, optionally held
/// back until released, and the progress writes the session made.
final class FakeReaderServer {
  FakeReaderServer(this.pages);

  final Map<int, List<String>> pages;
  final Map<int, Completer<void>> holds = {};
  final List<int> loads = [];
  final List<(int, ChapterChange)> writes = [];
  final Set<int> failing = {};

  Future<List<String>> load(int chapterId) async {
    loads.add(chapterId);
    await holds[chapterId]?.future;
    if (failing.contains(chapterId)) throw StateError('load $chapterId');
    return pages[chapterId] ?? const [];
  }

  Future<void> write(int chapterId, ChapterChange patch) async =>
      writes.add((chapterId, patch));

  ReaderSession session({
    required ChapterDto entry,
    required int initialPage,
    Duration saveDelay = const Duration(seconds: 2),
  }) =>
      ReaderSession(
        entryChapter: entry,
        entryPages: pages[entry.id]!,
        initialPage: initialPage,
        loadPages: load,
        writeProgress: write,
        saveDelay: saveDelay,
      );
}

/// Puts decoded images for [urls] in the image cache, so pages render without
/// a network. Call [PaintingBinding.imageCache] `clear` after the test.
Future<void> seedReaderImages(
  WidgetTester tester,
  Iterable<String> urls, {
  Size Function(String url) sizeOf = _pageSize,
}) async {
  for (final url in urls) {
    final size = sizeOf(url);
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
        .drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final picture = recorder.endRecording();
    final image = await tester.runAsync(
      () => picture.toImage(size.width.toInt(), size.height.toInt()),
    );
    picture.dispose();
    PaintingBinding.instance.imageCache.putIfAbsent(
      CachedNetworkImageProvider('http://127.0.0.1:4567$url'),
      () =>
          OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image!))),
    );
  }
}

Size _pageSize(String url) => const Size(800, 1200);
