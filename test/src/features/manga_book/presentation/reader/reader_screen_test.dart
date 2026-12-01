import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tachidesk_sorayomi/src/constants/enum.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/data/manga_book/manga_book_repository.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/domain/chapter_batch/chapter_batch_model.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/domain/chapter_page/chapter_page_model.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/reader_screen.dart';
import 'package:tachidesk_sorayomi/src/global_providers/global_providers.dart';
import 'package:tachidesk_sorayomi/src/l10n/generated/app_localizations.dart';

import 'reader_fixtures.dart';

class _Repository extends MangaBookRepository {
  _Repository(this.entry)
      : super(GraphQLClient(
            cache: GraphQLCache(),
            link: Link.function((request, [forward]) async* {})));

  final ChapterDto entry;
  late final chapters = [
    readerTestChapter(1, pageCount: 3),
    entry,
    readerTestChapter(3, pageCount: 3),
  ];

  @override
  Future<MangaDto?> getManga({required int mangaId}) async => readerTestManga();

  @override
  Future<ChapterDto?> getChapter({required int chapterId}) async =>
      chapters.firstWhere((chapter) => chapter.id == chapterId);

  @override
  Future<ChapterPagesDto?> getChapterPages({required int chapterId}) async =>
      ChapterPagesDto.fromJson({
        '__typename': 'FetchChapterPagesPayload',
        'chapter': {
          '__typename': 'ChapterType',
          'id': chapterId,
          'pageCount': 3,
        },
        'pages': readerTestPages(chapterId, 3),
      });

  @override
  Future<List<ChapterDto>?> getChapterList(int mangaId) async => chapters;

  @override
  Future<void> putChapter({
    required int chapterId,
    required ChapterChange patch,
  }) async {}
}

void main() {
  final entries = {
    'unread': readerTestChapter(2, pageCount: 3),
    'in progress': readerTestChapter(2, pageCount: 3, lastPageRead: 1),
    'read': readerTestChapter(2, pageCount: 3, lastPageRead: 2, isRead: true),
    'unread at last page': readerTestChapter(2, pageCount: 3, lastPageRead: 2),
  };
  for (final mode in ReaderMode.values) {
    for (final MapEntry(key: state, value: entry) in entries.entries) {
      testWidgets('$mode $state: opening a chapter shows its pages',
          (tester) async {
        SharedPreferences.setMockInitialValues({
          'readerMode': mode.index,
        });
        final preferences = await SharedPreferences.getInstance();
        await seedReaderImages(tester, [
          for (final id in [1, 2, 3]) ...readerTestPages(id, 3),
        ]);
        addTearDown(PaintingBinding.instance.imageCache.clear);
        await tester.pumpWidget(ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            mangaBookRepositoryProvider.overrideWithValue(_Repository(entry)),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const ReaderScreen(mangaId: 1, chapterId: 2),
          ),
        ));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          find.byWidgetPredicate((widget) {
            final key = widget.key;
            return key is ValueKey<String> && key.value.contains('-page-2-');
          }),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
