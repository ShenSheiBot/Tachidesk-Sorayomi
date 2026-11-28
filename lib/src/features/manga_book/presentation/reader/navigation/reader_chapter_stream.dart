// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';

/// One page of the reader stream, addressed by its chapter.
@immutable
final class ReaderStreamPage {
  const ReaderStreamPage({
    required this.chapterId,
    required this.pageIndex,
    required this.url,
  });

  final int chapterId;
  final int pageIndex;
  final String url;

  @override
  bool operator ==(Object other) =>
      other is ReaderStreamPage &&
      other.chapterId == chapterId &&
      other.pageIndex == pageIndex;

  @override
  int get hashCode => Object.hash(chapterId, pageIndex);
}

/// The loaded chapters of a reader session as one continuous list of pages.
///
/// Chapters are kept in reading order. A chapter without pages is still
/// recorded as loaded so the stream can continue past it.
@immutable
final class ReaderChapterStream {
  const ReaderChapterStream._(
      this.chapterIds, this.pages, this._start, this._count);

  factory ReaderChapterStream.single(int chapterId, List<String> pages) =>
      ReaderChapterStream._build([(chapterId, pages)]);

  factory ReaderChapterStream._build(List<(int, List<String>)> chapters) {
    final pages = <ReaderStreamPage>[];
    final start = <int, int>{};
    final count = <int, int>{};
    for (final (chapterId, urls) in chapters) {
      start[chapterId] = pages.length;
      count[chapterId] = urls.length;
      for (var index = 0; index < urls.length; index++) {
        pages.add(ReaderStreamPage(
          chapterId: chapterId,
          pageIndex: index,
          url: urls[index],
        ));
      }
    }
    return ReaderChapterStream._(
      List.unmodifiable([for (final (id, _) in chapters) id]),
      List.unmodifiable(pages),
      start,
      count,
    );
  }

  final List<int> chapterIds;
  final List<ReaderStreamPage> pages;
  final Map<int, int> _start;
  final Map<int, int> _count;

  int get firstChapterId => chapterIds.first;
  int get lastChapterId => chapterIds.last;

  bool contains(int chapterId) => _start.containsKey(chapterId);

  int pageCount(int chapterId) => _count[chapterId] ?? 0;

  /// Stream index of [pageIndex] in [chapterId], clamped to that chapter.
  /// Returns null for a chapter that is not loaded or has no pages.
  int? indexOf(int chapterId, int pageIndex) {
    final count = pageCount(chapterId);
    if (count == 0) return null;
    return _start[chapterId]! + pageIndex.clamp(0, count - 1);
  }

  /// Whether a chapter after (or before) [chapterId] contributes pages.
  bool hasPagesAfter(int chapterId) => _hasPagesBeyond(chapterId, 1);
  bool hasPagesBefore(int chapterId) => _hasPagesBeyond(chapterId, -1);

  bool _hasPagesBeyond(int chapterId, int step) {
    for (var i = chapterIds.indexOf(chapterId) + step;
        i >= 0 && i < chapterIds.length;
        i += step) {
      if (pageCount(chapterIds[i]) > 0) return true;
    }
    return false;
  }

  ReaderChapterStream prepend(int chapterId, List<String> pages) =>
      ReaderChapterStream._build([
        (chapterId, pages),
        for (final id in chapterIds) (id, _urls(id)),
      ]);

  ReaderChapterStream append(int chapterId, List<String> pages) =>
      ReaderChapterStream._build([
        for (final id in chapterIds) (id, _urls(id)),
        (chapterId, pages),
      ]);

  List<String> _urls(int chapterId) => [
        for (final page
            in pages.skip(_start[chapterId]!).take(_count[chapterId]!))
          page.url,
      ];
}
