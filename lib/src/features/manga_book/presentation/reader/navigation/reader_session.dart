// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../domain/chapter/chapter_model.dart';
import '../../../domain/chapter_batch/chapter_batch_model.dart';
import 'reader_chapter_stream.dart';
import 'reader_navigation.dart';
import 'reader_progress_debouncer.dart';

enum ReaderStreamEdge { idle, loading, failed, exhausted }

typedef ReaderChapterPagesLoader = Future<List<String>> Function(int chapterId);
typedef ReaderProgressWriter = Future<void> Function(
  int chapterId,
  ChapterChange patch,
);
typedef ReaderProgressSaved = void Function(
  int chapterId, {
  required bool completed,
});

/// One reading session: the continuous page stream of adjacent chapters, the
/// page on screen, and per-chapter progress.
///
/// Neighbor chapters load in the background so paging never waits at a
/// chapter boundary. Progress records the latest page shown in each chapter;
/// reaching a chapter's last page marks it read.
class ReaderSession extends ChangeNotifier {
  ReaderSession({
    required ChapterDto entryChapter,
    required List<String> entryPages,
    required int initialPage,
    required this.loadPages,
    required this.writeProgress,
    this.onProgressSaved,
    Duration saveDelay = const Duration(seconds: 2),
  }) : _stream = ReaderChapterStream.single(entryChapter.id, entryPages) {
    _chapters = [entryChapter];
    _progress[entryChapter.id] = (
      page: entryChapter.lastPageRead,
      isRead: entryChapter.isRead,
    );
    _debouncer = ReaderProgressDebouncer<ReaderStreamPage>(
      onSave: _write,
      delay: saveDelay,
    );
    final index = _stream.indexOf(entryChapter.id, initialPage);
    if (index != null) {
      _current = _stream.pages[index];
      _recordProgress(_current!);
    }
  }

  final ReaderChapterPagesLoader loadPages;
  final ReaderProgressWriter writeProgress;
  final ReaderProgressSaved? onProgressSaved;

  late final ReaderProgressDebouncer<ReaderStreamPage> _debouncer;
  ReaderChapterStream _stream;
  ReaderStreamPage? _current;
  List<ChapterDto> _chapters = const [];
  bool _chaptersKnown = false;
  final Map<int, ({int page, bool isRead})> _progress = {};
  final Map<ReadingDirection, ReaderStreamEdge> _loading = {};
  final Map<ReadingDirection, Future<bool>> _extending = {};
  int? _pendingChapterId;
  bool _disposed = false;

  ReaderChapterStream get stream => _stream;

  /// The page on screen; null until a loaded chapter has pages, when the
  /// entry chapter has none.
  ReaderStreamPage? get current => _current;

  ReaderStreamEdge edge(ReadingDirection direction) {
    final loading = _loading[direction];
    if (loading != null) return loading;
    return _chaptersKnown &&
            neighbor(_edgeChapterId(direction), direction) == null
        ? ReaderStreamEdge.exhausted
        : ReaderStreamEdge.idle;
  }

  int _edgeChapterId(ReadingDirection direction) =>
      direction == ReadingDirection.forward
          ? _stream.lastChapterId
          : _stream.firstChapterId;

  ChapterDto? chapter(int chapterId) {
    for (final chapter in _chapters) {
      if (chapter.id == chapterId) return chapter;
    }
    return null;
  }

  ChapterDto? neighbor(int chapterId, ReadingDirection direction) {
    final index = _chapters.indexWhere((chapter) => chapter.id == chapterId);
    if (index == -1) return null;
    final target =
        direction == ReadingDirection.forward ? index + 1 : index - 1;
    return target >= 0 && target < _chapters.length ? _chapters[target] : null;
  }

  void updateChapters(List<ChapterDto> chapters) {
    if (_disposed) return;
    _chapters = [...chapters]..sort((a, b) => a.index.compareTo(b.index));
    _chaptersKnown = true;
    for (final chapter in _chapters) {
      _progress.putIfAbsent(
        chapter.id,
        () => (
          page: chapter.lastPageRead,
          isRead: chapter.isRead,
        ),
      );
    }
    notifyListeners();
    _loadMissingNeighbors();
  }

  /// Called by a reader view whenever a different page settles on screen.
  void show(ReaderStreamPage page) {
    if (_disposed || page == _current) return;
    _current = page;
    notifyListeners();
    _recordProgress(page);
    _loadMissingNeighbors();
  }

  /// Loads chapters beyond the stream edge in [direction] until one with
  /// pages is added. Returns whether pages were added.
  Future<bool> extend(ReadingDirection direction) =>
      _extending[direction] ??= _extend(direction).whenComplete(() {
        _extending.remove(direction);
      });

  Future<bool> _extend(ReadingDirection direction) async {
    while (!_disposed) {
      final target = neighbor(_edgeChapterId(direction), direction);
      if (target == null) return false;
      _setLoading(direction, ReaderStreamEdge.loading);
      final List<String> pages;
      try {
        pages = await loadPages(target.id);
      } catch (_) {
        _setLoading(direction, ReaderStreamEdge.failed);
        return false;
      }
      if (_disposed) return false;
      _stream = direction == ReadingDirection.forward
          ? _stream.append(target.id, pages)
          : _stream.prepend(target.id, pages);
      _loading.remove(direction);
      if (_current == null && pages.isNotEmpty) {
        // The entry chapter had no pages: start at the nearest page found.
        // Progress waits until the reader moves, so a chapter the reader only
        // landed in is not marked read.
        _current = _stream.pages[_stream.indexOf(
          target.id,
          direction == ReadingDirection.forward ? 0 : pages.length - 1,
        )!];
        Future(() {
          if (!_disposed) _loadMissingNeighbors();
        });
      }
      notifyListeners();
      if (pages.isNotEmpty) return true;
    }
    return false;
  }

  /// First page of the chapter adjacent to the current one, loading it when
  /// needed. Chapters without pages are skipped.
  Future<ReaderStreamPage?> chapterStart(ReadingDirection direction) async {
    var chapterId = _current?.chapterId;
    while (chapterId != null && !_disposed) {
      final target = neighbor(chapterId, direction);
      if (target == null) return null;
      while (!_stream.contains(target.id)) {
        if (!await extend(direction) && !_stream.contains(target.id)) {
          return null;
        }
      }
      final index = _stream.indexOf(target.id, 0);
      if (index != null) return _stream.pages[index];
      chapterId = target.id;
    }
    return null;
  }

  /// Saves pending progress and stops accepting new progress.
  Future<void> close() => _debouncer.flushAndClose();

  void _loadMissingNeighbors() {
    final current = _current;
    if (current == null) {
      if (_extending.isEmpty) {
        unawaited(() async {
          if (!await extend(ReadingDirection.forward) &&
              _current == null &&
              !_disposed) {
            await extend(ReadingDirection.backward);
          }
        }());
      }
      return;
    }
    for (final direction in ReadingDirection.values) {
      final hasPages = direction == ReadingDirection.forward
          ? _stream.hasPagesAfter(current.chapterId)
          : _stream.hasPagesBefore(current.chapterId);
      if (!hasPages && edge(direction) == ReaderStreamEdge.idle) {
        unawaited(extend(direction));
      }
    }
  }

  void _recordProgress(ReaderStreamPage page) {
    final pendingChapterId = _pendingChapterId;
    if (pendingChapterId != null && pendingChapterId != page.chapterId) {
      unawaited(_debouncer.flush());
    }
    if (page.pageIndex >= _stream.pageCount(page.chapterId) - 1) {
      _pendingChapterId = null;
      unawaited(_debouncer.saveNow(page));
    } else {
      _pendingChapterId = page.chapterId;
      _debouncer.schedule(page);
    }
  }

  Future<bool> _write(ReaderStreamPage page) async {
    final known = _progress[page.chapterId];
    final wasRead = known?.isRead ?? false;
    final completing =
        page.pageIndex >= _stream.pageCount(page.chapterId) - 1 && !wasRead;
    if (known?.page == page.pageIndex && !completing) return true;
    try {
      await writeProgress(
        page.chapterId,
        ChapterChange(
          lastPageRead: page.pageIndex,
          isRead: completing ? true : null,
        ),
      );
    } catch (_) {
      return false;
    }
    _progress[page.chapterId] = (
      page: page.pageIndex,
      isRead: wasRead || completing,
    );
    onProgressSaved?.call(page.chapterId, completed: completing);
    return true;
  }

  void _setLoading(ReadingDirection direction, ReaderStreamEdge value) {
    if (_disposed || _loading[direction] == value) return;
    _loading[direction] = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _debouncer.dispose();
    super.dispose();
  }
}
