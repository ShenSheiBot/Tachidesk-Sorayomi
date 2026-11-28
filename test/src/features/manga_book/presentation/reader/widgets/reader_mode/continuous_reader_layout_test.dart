import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tachidesk_sorayomi/src/constants/enum.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/controller/reader_controller.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/navigation/reader_navigation.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/widgets/reader_mode/continuous_reader_mode.dart';
import 'package:tachidesk_sorayomi/src/global_providers/global_providers.dart';
import 'package:tachidesk_sorayomi/src/l10n/generated/app_localizations.dart';
import 'package:tachidesk_sorayomi/src/widgets/server_image.dart';

import '../../reader_fixtures.dart';
import '../reader_mouse_wheel_test.dart' show wheel;

void main() {
  for (final mode in [ReaderMode.continuousVertical, ReaderMode.webtoon]) {
    for (final delayed in [false, true]) {
      testWidgets(
          '$mode ${delayed ? 'asynchronously loaded' : 'cached'} images join edges and scroll both ways',
          (tester) async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        // Seed decoded images, leaving the real ServerImage/list layout intact.
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawRect(
            const Rect.fromLTWH(0, 0, 800, 200), Paint()..color = Colors.white);
        final picture = recorder.endRecording();
        final image = await tester.runAsync(() => picture.toImage(800, 200));
        picture.dispose();
        final pending = Completer<ImageInfo>();
        final firstFrame = ImageInfo(image: image!.clone());
        if (!delayed) pending.complete(firstFrame);
        for (var i = 0; i < 10; i++) {
          PaintingBinding.instance.imageCache.putIfAbsent(
            CachedNetworkImageProvider('http://127.0.0.1:4567/page-$i.png'),
            () => OneFrameImageStreamCompleter(i == 0
                ? pending.future
                : Future.value(ImageInfo(image: image.clone()))),
          );
        }
        image.dispose();
        final chapter = readerTestChapter(1);
        final session = FakeReaderServer({
          1: List.generate(10, (i) => '/page-$i.png'),
        }).session(entry: chapter, initialPage: 0);
        await tester.pumpWidget(ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            chapterProvider(chapterId: 1).overrideWith((_) => chapter),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ContinuousReaderMode(
              manga: readerTestManga(),
              session: session,
              initialOverlayVisible: false,
              navigation: ResolvedReaderNavigation.fromMode(mode),
            ),
          ),
        ));
        final first = find.byType(ServerImage).at(0);
        final second = find.byType(ServerImage).at(1);
        if (delayed) {
          expect(tester.getSize(first).height, 420);
          pending.complete(firstFrame);
          await tester.pump();
          await tester.pump();
          final raw =
              find.descendant(of: first, matching: find.byType(RawImage));
          final loadedTop = tester.getTopLeft(first).dy;
          // Once decoded, even the first fade frame must use the real image
          // height. A fading placeholder must not center it in an oversized box.
          for (final duration in [
            Duration.zero,
            const Duration(milliseconds: 600),
            const Duration(milliseconds: 500)
          ]) {
            await tester.pump(duration);
            expect(tester.getSize(first), const Size(800, 200));
            expect(tester.getTopLeft(first).dy, loadedTop);
            expect(tester.getTopLeft(raw).dy, loadedTop);
            expect(tester.getTopLeft(second).dy, loadedTop + 200);
          }
        } else {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(tester.getBottomLeft(first).dy, tester.getTopLeft(second).dy);
        expect(tester.getSize(first), const Size(800, 200));
        final initialTop = tester.getTopLeft(first).dy;
        await wheel(tester, 100);
        expect(tester.getTopLeft(first).dy, initialTop - 100);
        await wheel(tester, -100);
        expect(tester.getTopLeft(first).dy, initialTop);
        await tester.pumpWidget(const SizedBox.shrink());
        session.dispose();
        PaintingBinding.instance.imageCache.clear();
      });
    }
  }
}
