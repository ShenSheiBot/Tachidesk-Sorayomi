import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/navigation/reader_navigation.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/navigation/reader_session.dart';

import '../reader_fixtures.dart';

void main() {
  FakeReaderServer server() => FakeReaderServer({
        1: readerTestPages(1, 4),
        2: readerTestPages(2, 5),
        3: readerTestPages(3, 3),
      });
  final chapters = [
    readerTestChapter(3, pageCount: 3),
    readerTestChapter(1, pageCount: 4),
    readerTestChapter(2, pageCount: 5),
  ];

  test('loads both neighbors so the stream continues across chapters',
      () async {
    final fake = server();
    final session = fake.session(entry: chapters[2], initialPage: 2);
    addTearDown(session.dispose);
    session.updateChapters(chapters);
    await pumpEventQueue();

    expect(session.stream.chapterIds, [1, 2, 3]);
    expect(session.current, session.stream.pages[6]);
    expect(session.edge(ReadingDirection.backward), ReaderStreamEdge.exhausted);
    expect(session.edge(ReadingDirection.forward), ReaderStreamEdge.exhausted);
  });

  testWidgets('records the latest page, also when reading moves backward',
      (tester) async {
    final fake = server();
    final session = fake.session(
      entry: readerTestChapter(2, lastPageRead: 1),
      initialPage: 1,
    );
    final stream = session.stream;
    session.show(stream.pages[3]);
    await tester.pump(const Duration(milliseconds: 500));
    session.show(stream.pages[2]);
    await tester.pump(const Duration(seconds: 3));

    expect(fake.writes.map((write) => write.$2.toJson()), [
      {'lastPageRead': 2},
    ]);
    session.dispose();
  });

  testWidgets('completing a chapter keeps its page and marks it read once',
      (tester) async {
    final fake = server();
    final session = fake.session(entry: chapters[2], initialPage: 3);
    final stream = session.stream;
    session.show(stream.pages[4]);
    await tester.pump();
    expect(fake.writes.single.$2.toJson(), {'lastPageRead': 4, 'isRead': true});

    // Re-reading the completed chapter still records the page.
    session.show(stream.pages[1]);
    await tester.pump(const Duration(seconds: 3));
    session.show(stream.pages[4]);
    await tester.pump();
    expect(fake.writes.skip(1).map((write) => write.$2.toJson()), [
      {'lastPageRead': 1},
      {'lastPageRead': 4},
    ]);
    session.dispose();
  });

  testWidgets('entering a one-page chapter marks it read', (tester) async {
    final fake = FakeReaderServer({1: readerTestPages(1, 1)});
    final session =
        fake.session(entry: readerTestChapter(1, pageCount: 1), initialPage: 0);
    await tester.pump();
    expect(fake.writes.single.$2.toJson(), {'lastPageRead': 0, 'isRead': true});
    session.dispose();
  });

  testWidgets('leaving a chapter saves its pending page right away',
      (tester) async {
    final fake = server();
    final session = fake.session(entry: chapters[2], initialPage: 0);
    session.updateChapters(chapters);
    await tester.pump();
    final stream = session.stream;
    session.show(stream.pages[stream.indexOf(2, 2)!]);
    session.show(stream.pages[stream.indexOf(3, 1)!]);
    await tester.pump();

    expect(fake.writes.single.$1, 2);
    expect(fake.writes.single.$2.toJson(), {'lastPageRead': 2});
    await tester.pump(const Duration(seconds: 3));
    expect(fake.writes.last.$1, 3);
    expect(fake.writes.last.$2.toJson(), {'lastPageRead': 1});
    session.dispose();
  });

  test('close saves the pending page', () async {
    final fake = server();
    final session = fake.session(entry: chapters[2], initialPage: 0);
    addTearDown(session.dispose);
    session.show(session.stream.pages[2]);
    await session.close();
    expect(fake.writes.single.$2.toJson(), {'lastPageRead': 2});
  });

  test('chapter jumps land on the first page of the adjacent chapter',
      () async {
    final fake = server();
    final session = fake.session(entry: chapters[2], initialPage: 3);
    addTearDown(session.dispose);
    session.updateChapters(chapters);

    final previous = await session.chapterStart(ReadingDirection.backward);
    expect((previous!.chapterId, previous.pageIndex), (1, 0));
    final next = await session.chapterStart(ReadingDirection.forward);
    expect((next!.chapterId, next.pageIndex), (3, 0));

    session.show(next);
    expect(await session.chapterStart(ReadingDirection.forward), isNull);
  });

  test('chapters without pages are skipped', () async {
    final fake = FakeReaderServer({
      1: readerTestPages(1, 2),
      2: const [],
      3: readerTestPages(3, 2),
    });
    final session = fake.session(entry: readerTestChapter(1), initialPage: 0);
    addTearDown(session.dispose);
    session.updateChapters(
      [
        for (final id in [1, 2, 3]) readerTestChapter(id)
      ],
    );
    await pumpEventQueue();

    expect(session.stream.chapterIds, [1, 2, 3]);
    final next = await session.chapterStart(ReadingDirection.forward);
    expect((next!.chapterId, next.pageIndex), (3, 0));
  });

  test('an entry chapter without pages continues at the next chapter',
      () async {
    final fake = FakeReaderServer({
      1: const [],
      2: readerTestPages(2, 3),
    });
    final session = fake.session(entry: readerTestChapter(1), initialPage: 0);
    addTearDown(session.dispose);
    expect(session.current, isNull);
    session.updateChapters([readerTestChapter(1), readerTestChapter(2)]);
    await pumpEventQueue();

    expect((session.current!.chapterId, session.current!.pageIndex), (2, 0));
  });

  test('an empty last chapter falls back without touching progress', () async {
    final fake = FakeReaderServer({
      1: readerTestPages(1, 4),
      2: const [],
    });
    final session = fake.session(entry: readerTestChapter(2), initialPage: 0);
    addTearDown(session.dispose);
    session.updateChapters([
      readerTestChapter(1, lastPageRead: 1),
      readerTestChapter(2),
    ]);
    await pumpEventQueue();

    expect((session.current!.chapterId, session.current!.pageIndex), (1, 3));
    await session.close();
    expect(fake.writes, isEmpty);
  });

  test('a failed load is reported and can be retried', () async {
    final fake = server()..failing.add(3);
    final session = fake.session(entry: chapters[2], initialPage: 0);
    addTearDown(session.dispose);
    session.updateChapters(chapters);
    await pumpEventQueue();
    expect(session.edge(ReadingDirection.forward), ReaderStreamEdge.failed);
    expect(session.stream.chapterIds, [1, 2]);

    fake.failing.clear();
    expect(await session.extend(ReadingDirection.forward), isTrue);
    expect(session.stream.chapterIds, [1, 2, 3]);
    expect(session.edge(ReadingDirection.forward), ReaderStreamEdge.exhausted);
  });

  test('concurrent extensions share one load', () async {
    final fake = server()..holds[3] = Completer();
    final session = fake.session(entry: chapters[2], initialPage: 0);
    addTearDown(session.dispose);
    session.updateChapters(chapters);
    final first = session.extend(ReadingDirection.forward);
    final second = session.extend(ReadingDirection.forward);
    fake.holds[3]!.complete();
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(fake.loads.where((id) => id == 3), hasLength(1));
  });
}
