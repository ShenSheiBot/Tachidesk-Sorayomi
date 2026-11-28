import 'package:flutter_test/flutter_test.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/navigation/reader_chapter_stream.dart';

void main() {
  final stream = ReaderChapterStream.single(2, ['b0', 'b1', 'b2'])
      .prepend(1, ['a0', 'a1']).append(3, const []).append(4, ['d0']);

  test('lays out loaded chapters as one page list in reading order', () {
    expect(stream.chapterIds, [1, 2, 3, 4]);
    expect(stream.pages.map((page) => page.url),
        ['a0', 'a1', 'b0', 'b1', 'b2', 'd0']);
    expect(
      stream.pages.map((page) => (page.chapterId, page.pageIndex)),
      [(1, 0), (1, 1), (2, 0), (2, 1), (2, 2), (4, 0)],
    );
  });

  test('maps chapter pages to stream indexes within their chapter', () {
    expect(stream.indexOf(1, 1), 1);
    expect(stream.indexOf(2, 0), 2);
    expect(stream.indexOf(2, 99), 4);
    expect(stream.indexOf(2, -1), 2);
    expect(stream.indexOf(3, 0), isNull);
    expect(stream.indexOf(9, 0), isNull);
    expect(stream.pageCount(3), 0);
    expect(stream.contains(3), isTrue);
  });

  test('looks past chapters without pages for neighbor pages', () {
    expect(stream.hasPagesAfter(2), isTrue);
    expect(stream.hasPagesAfter(4), isFalse);
    expect(stream.hasPagesBefore(2), isTrue);
    expect(stream.hasPagesBefore(1), isFalse);
    final emptyTail = ReaderChapterStream.single(1, ['a']).append(2, const []);
    expect(emptyTail.hasPagesAfter(1), isFalse);
  });
}
