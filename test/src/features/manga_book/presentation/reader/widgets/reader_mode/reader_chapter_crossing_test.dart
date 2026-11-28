import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tachidesk_sorayomi/src/constants/enum.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/controller/reader_controller.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/navigation/reader_navigation.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/navigation/reader_session.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/widgets/reader_mode/continuous_reader_mode.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/widgets/reader_mode/single_page_reader_mode.dart';
import 'package:tachidesk_sorayomi/src/global_providers/global_providers.dart';
import 'package:tachidesk_sorayomi/src/l10n/generated/app_localizations.dart';

import '../../reader_fixtures.dart';

final _chapters = [
  for (final id in [1, 2, 3]) readerTestChapter(id)
];

FakeReaderServer _server() => FakeReaderServer({
      for (final id in [1, 2, 3]) id: readerTestPages(id, 3),
    });

Future<void> _pumpReader(
  WidgetTester tester,
  ReaderSession session,
  Widget Function(ReaderSession session) reader, {
  bool settle = true,
  Size Function(String url)? sizeOf,
}) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final urls = [
    for (final id in [1, 2, 3]) ...readerTestPages(id, 3)
  ];
  if (sizeOf == null) {
    await seedReaderImages(tester, urls);
  } else {
    await seedReaderImages(tester, urls, sizeOf: sizeOf);
  }
  addTearDown(PaintingBinding.instance.imageCache.clear);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      for (final chapter in _chapters)
        chapterProvider(chapterId: chapter.id).overrideWith((_) => chapter),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: reader(session),
    ),
  ));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(seconds: 1));
  }
}

Widget _single(ReaderSession session) => SinglePageReaderMode(
      manga: readerTestManga(),
      session: session,
      initialOverlayVisible: false,
      navigation:
          ResolvedReaderNavigation.fromMode(ReaderMode.singleHorizontalLTR),
    );

Widget _continuous(ReaderSession session) => ContinuousReaderMode(
      manga: readerTestManga(),
      session: session,
      initialOverlayVisible: false,
      navigation: ResolvedReaderNavigation.fromMode(ReaderMode.webtoon),
    );

/// The page whose image fills the most of the screen.
(int, int) _pageOnScreen(WidgetTester tester) {
  final screen =
      Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
  (int, int)? best;
  var bestArea = 0.0;
  for (final element in find.byWidgetPredicate((widget) {
    final key = widget.key;
    return key is ValueKey<String> &&
        RegExp(r'^(single|continuous)-page-').hasMatch(key.value);
  }).evaluate()) {
    final box = element.renderObject! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final visible = rect.intersect(screen);
    final area = visible.isEmpty ? 0.0 : visible.width * visible.height;
    if (area > bestArea) {
      final parts = (element.widget.key! as ValueKey<String>).value.split('-');
      best = (int.parse(parts[2]), int.parse(parts[3]));
      bestArea = area;
    }
  }
  return best!;
}

(int, int) _current(ReaderSession session) =>
    (session.current!.chapterId, session.current!.pageIndex);

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key,
    {bool shift = false}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('single page: paging crosses chapters in both directions',
      (tester) async {
    final session = _server().session(entry: _chapters[1], initialPage: 0);
    session.updateChapters(_chapters);
    await _pumpReader(tester, session, _single);
    expect(_pageOnScreen(tester), (2, 0));

    await _press(tester, LogicalKeyboardKey.space, shift: true);
    expect(_pageOnScreen(tester), (1, 2));
    expect(_current(session), (1, 2));

    for (final expected in [(2, 0), (2, 1), (2, 2), (3, 0)]) {
      await _press(tester, LogicalKeyboardKey.space);
      expect(_pageOnScreen(tester), expected);
      expect(_current(session), expected);
    }

    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
  });

  testWidgets('single page: chapter keys jump to the first page of a chapter',
      (tester) async {
    final session = _server().session(entry: _chapters[1], initialPage: 2);
    session.updateChapters(_chapters);
    await _pumpReader(tester, session, _single);

    // In horizontal modes the vertical arrows change chapter.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_pageOnScreen(tester), (1, 0));
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_pageOnScreen(tester), (2, 0));
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_pageOnScreen(tester), (3, 0));

    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
  });

  for (final (name, reader) in [
    ('single page', _single),
    ('continuous', _continuous),
  ]) {
    testWidgets('$name: a chapter loading before the page stays put',
        (tester) async {
      final server = _server()..holds[1] = Completer();
      final session = server.session(entry: _chapters[1], initialPage: 1);
      session.updateChapters(_chapters);
      await _pumpReader(tester, session, reader, settle: false);
      expect(_pageOnScreen(tester), (2, 1));

      server.holds[1]!.complete();
      await tester.pump();
      expect(session.stream.chapterIds, [1, 2, 3]);
      expect(_pageOnScreen(tester), (2, 1));
      await tester.pumpAndSettle();
      expect(_pageOnScreen(tester), (2, 1));
      expect(_current(session), (2, 1));

      await tester.pumpWidget(const SizedBox.shrink());
      session.dispose();
    });
  }

  testWidgets('continuous: scrolling runs from one chapter into the next',
      (tester) async {
    final session = _server().session(entry: _chapters[1], initialPage: 0);
    session.updateChapters(_chapters);
    await _pumpReader(tester, session, _continuous);
    expect(_pageOnScreen(tester), (2, 0));

    for (var i = 0; i < 3; i++) {
      await _press(tester, LogicalKeyboardKey.space);
    }
    expect(_pageOnScreen(tester), (3, 0));
    expect(_current(session), (3, 0));

    for (var i = 0; i < 4; i++) {
      await _press(tester, LogicalKeyboardKey.space, shift: true);
    }
    expect(_pageOnScreen(tester), (1, 2));
    expect(_current(session), (1, 2));

    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
  });

  testWidgets('continuous: chapter keys jump to far chapter starts',
      (tester) async {
    final session = _server().session(entry: _chapters[1], initialPage: 2);
    session.updateChapters(_chapters);
    await _pumpReader(tester, session, _continuous);
    expect(_pageOnScreen(tester), (2, 2));

    // In vertical modes the horizontal arrows change chapter.
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_pageOnScreen(tester), (1, 0));
    expect(_current(session), (1, 0));
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_pageOnScreen(tester), (2, 0));
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_pageOnScreen(tester), (3, 0));
    // The list still scrolls both ways after re-anchoring.
    await _press(tester, LogicalKeyboardKey.space, shift: true);
    expect(_pageOnScreen(tester), (2, 2));

    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
  });

  testWidgets('continuous: a jump back to the anchored page re-anchors',
      (tester) async {
    final session = _server().session(entry: _chapters[1], initialPage: 0);
    session.updateChapters(_chapters);
    await _pumpReader(tester, session, _continuous);
    for (var i = 0; i < 5; i++) {
      await _press(tester, LogicalKeyboardKey.space);
    }
    expect(_pageOnScreen(tester), (3, 2));

    // Chapter 2 page 0 is the page the list was opened on.
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_pageOnScreen(tester), (2, 0));
    expect(_current(session), (2, 0));

    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
  });

  testWidgets('continuous: a short last page still finishes its chapter',
      (tester) async {
    final server = _server();
    final session = server.session(entry: _chapters[0], initialPage: 0);
    session.updateChapters(_chapters);
    await _pumpReader(
      tester,
      session,
      _continuous,
      sizeOf: (url) => url == readerTestPages(1, 3).last
          ? const Size(800, 200)
          : const Size(800, 1200),
    );
    for (var i = 0; i < 4; i++) {
      await _press(tester, LogicalKeyboardKey.space);
    }
    expect(_current(session).$1, 2);
    final chapterOneWrites = [
      for (final write in server.writes)
        if (write.$1 == 1) write.$2.toJson(),
    ];
    expect(chapterOneWrites.last['isRead'], isTrue);
    expect(chapterOneWrites.last['lastPageRead'], 2);

    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
  });

  testWidgets('continuous: stepping back moves past a short last page',
      (tester) async {
    final server = _server();
    final session = server.session(entry: _chapters[1], initialPage: 0);
    session.updateChapters(_chapters);
    await _pumpReader(
      tester,
      session,
      _continuous,
      sizeOf: (url) => url == readerTestPages(1, 3).last
          ? const Size(800, 200)
          : const Size(800, 1200),
    );
    expect(_current(session), (2, 0));

    await _press(tester, LogicalKeyboardKey.space, shift: true);
    expect(_current(session), (1, 1));
    await _press(tester, LogicalKeyboardKey.space, shift: true);
    expect(_current(session), (1, 0));
    // Paging back over a chapter end does not finish that chapter.
    expect(
      server.writes.where((write) => write.$2.toJson()['isRead'] == true),
      isEmpty,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
  });

  testWidgets('switching reader mode keeps the page on screen', (tester) async {
    final session = _server().session(entry: _chapters[1], initialPage: 0);
    session.updateChapters(_chapters);
    final mode = ValueNotifier<Widget Function(ReaderSession)>(_single);
    addTearDown(mode.dispose);
    await _pumpReader(
      tester,
      session,
      (session) => ValueListenableBuilder(
        valueListenable: mode,
        builder: (_, reader, __) => reader(session),
      ),
    );
    await _press(tester, LogicalKeyboardKey.space);
    await _press(tester, LogicalKeyboardKey.space);
    expect(_current(session), (2, 2));

    mode.value = _continuous;
    await tester.pumpAndSettle();
    expect(_pageOnScreen(tester), (2, 2));
    expect(_current(session), (2, 2));

    await tester.pumpWidget(const SizedBox.shrink());
    session.dispose();
  });
}
