// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../constants/enum.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../widgets/custom_circular_progress_indicator.dart';
import '../../../history/presentation/history_controller.dart';
import '../../../library/presentation/category/controller/edit_category_controller.dart';
import '../../../library/presentation/library/controller/library_controller.dart';
import '../../../settings/presentation/reader/widgets/reader_ignore_safe_area_tile/reader_ignore_safe_area_tile.dart';
import '../../../settings/presentation/reader/widgets/reader_initial_overlay_tile/reader_initial_overlay_tile.dart';
import '../../../settings/presentation/reader/widgets/reader_mode_tile/reader_mode_tile.dart';
import '../../data/manga_book/manga_book_repository.dart';
import '../../domain/manga/manga_model.dart';
import '../manga_details/controller/manga_details_controller.dart';
import 'controller/reader_controller.dart';
import 'navigation/reader_navigation.dart';
import 'navigation/reader_session.dart';
import 'widgets/reader_mode/continuous_reader_mode.dart';
import 'widgets/reader_mode/single_page_reader_mode.dart';
import 'widgets/reader_stream_edge.dart';

class ReaderScreen extends HookConsumerWidget {
  const ReaderScreen({
    super.key,
    required this.mangaId,
    required this.chapterId,
    this.showReaderLayoutAnimation = false,
  });
  final int mangaId;
  final int chapterId;
  final bool showReaderLayoutAnimation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mangaProvider = mangaWithIdProvider(mangaId: mangaId);
    final entryChapterProvider = chapterProvider(chapterId: chapterId);
    final manga = ref.watch(mangaProvider);
    final entryChapter = ref.watch(entryChapterProvider);
    final entryPages = ref.watch(chapterPagesProvider(chapterId: chapterId));
    final chapters =
        ref.watch(readerChapterListProvider(mangaId: mangaId)).valueOrNull;
    final defaultReaderMode = ref.watch(readerModeKeyProvider);
    final ignoreSafeArea = ref.watch(readerIgnoreSafeAreaProvider).ifNull();
    final initialOverlayVisible =
        ref.watch(readerInitialOverlayProvider).ifNull();

    final isExiting = useRef(false);
    final allowPop = useState(false);

    // The session starts from the entry chapter and then lives as long as
    // this screen; later provider refreshes do not restart it.
    final session = useState<ReaderSession?>(null);
    final entryChapterData = entryChapter.valueOrNull;
    final entryPagesData = entryPages.valueOrNull?.pages ?? const <String>[];
    final hasEntryPages = entryPages.hasValue;
    useEffect(() {
      if (session.value != null || entryChapterData == null || !hasEntryPages) {
        return null;
      }
      final repository = ref.read(mangaBookRepositoryProvider);
      session.value = ReaderSession(
        entryChapter: entryChapterData,
        entryPages: entryPagesData,
        initialPage: resolveInitialReaderPage(
          pageCount: entryPagesData.length,
          lastPageRead: entryChapterData.lastPageRead,
          isChapterRead: entryChapterData.isRead,
        ),
        loadPages: (chapterId) async =>
            (await repository.getChapterPages(chapterId: chapterId))?.pages ??
            const [],
        writeProgress: (chapterId, patch) =>
            repository.putChapter(chapterId: chapterId, patch: patch),
        onProgressSaved: (chapterId, {required completed}) {
          if (!context.mounted) return;
          ref.invalidate(readingHistoryProvider);
          if (!completed) return;
          ref.invalidate(chapterProvider(chapterId: chapterId));
          ref.invalidate(mangaChapterListProvider(mangaId: mangaId));
          ref.invalidate(categoryMangaListProvider(0));
          final categories = ref.read(categoryControllerProvider).valueOrNull;
          for (final category in categories ?? []) {
            ref.invalidate(categoryMangaListProvider(category.id));
          }
        },
      );
      return null;
    }, [entryChapterData, hasEntryPages]);
    useEffect(() => () => session.value?.dispose(), []);

    final sessionValue = session.value;
    final noSession = useMemoized(ChangeNotifier.new);
    useEffect(() => noSession.dispose, [noSession]);
    final hasPage = useListenableSelector(
      sessionValue ?? noSession,
      () => sessionValue?.current != null,
    );
    useEffect(() {
      if (chapters != null) sessionValue?.updateChapters(chapters);
      return null;
    }, [sessionValue, chapters]);

    useEffect(() {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      return () => SystemChrome.setEnabledSystemUIMode(
            SystemUiMode.manual,
            overlays: SystemUiOverlay.values,
          );
    }, []);

    Widget buildReader(MangaDto data, ReaderSession session) {
      if (!hasPage) {
        // The entry chapter has no pages; the session looks for a neighbor.
        return Scaffold(
          appBar: AppBar(title: Text(entryChapterData?.name ?? '')),
          body: ListenableBuilder(
            listenable: session,
            builder: (context, _) {
              final direction = session.edge(ReadingDirection.forward) ==
                      ReaderStreamEdge.exhausted
                  ? ReadingDirection.backward
                  : ReadingDirection.forward;
              return ReaderStreamEdgeIndicator(
                key: ValueKey(direction),
                session: session,
                direction: direction,
              );
            },
          ),
        );
      }
      final resolvedReaderMode = ResolvedReaderNavigation.resolveMode(
        mangaReaderMode: data.metaData.readerMode,
        defaultReaderMode: defaultReaderMode,
      );
      final navigation = ResolvedReaderNavigation.fromMode(resolvedReaderMode);
      final reader = switch (resolvedReaderMode) {
        ReaderMode.singleVertical ||
        ReaderMode.singleHorizontalRTL ||
        ReaderMode.singleHorizontalLTR =>
          SinglePageReaderMode(
            manga: data,
            session: session,
            initialOverlayVisible: initialOverlayVisible,
            navigation: navigation,
            showReaderLayoutAnimation: showReaderLayoutAnimation,
          ),
        ReaderMode.continuousHorizontalLTR ||
        ReaderMode.continuousHorizontalRTL ||
        ReaderMode.continuousVertical ||
        ReaderMode.webtoon ||
        ReaderMode.defaultReader =>
          ContinuousReaderMode(
            manga: data,
            session: session,
            initialOverlayVisible: initialOverlayVisible,
            navigation: navigation,
            showReaderLayoutAnimation: showReaderLayoutAnimation,
          ),
      };
      // A mode switch rebuilds the view at the page on screen.
      return KeyedSubtree(
        key: ValueKey('reader-content-${resolvedReaderMode.name}'),
        child: reader,
      );
    }

    return PopScope(
      canPop: allowPop.value,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || isExiting.value) return;
        isExiting.value = true;
        final activeSession = session.value;
        await activeSession?.close();
        if (!context.mounted) return;

        for (final id in activeSession?.stream.chapterIds ?? [chapterId]) {
          ref.invalidate(chapterProvider(chapterId: id));
        }
        ref.invalidate(mangaChapterListProvider(mangaId: mangaId));
        allowPop.value = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) Navigator.of(context).pop();
        });
      },
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: SafeArea(
            top: !ignoreSafeArea,
            bottom: !ignoreSafeArea,
            left: !ignoreSafeArea,
            right: !ignoreSafeArea,
            child: manga.showUiWhenData(
              context,
              (data) {
                if (data == null) return const SizedBox.shrink();
                if (sessionValue != null) {
                  return buildReader(data, sessionValue);
                }
                return entryChapter.showUiWhenData(
                  context,
                  (chapterData) {
                    if (chapterData == null) return const SizedBox.shrink();
                    return entryPages.showUiWhenData(
                      context,
                      (_) => const Center(
                        child: CenterSorayomiShimmerIndicator(),
                      ),
                      refresh: () => ref.refresh(
                        chapterPagesProvider(chapterId: chapterId).future,
                      ),
                      addScaffoldWrapper: true,
                    );
                  },
                  refresh: () => ref.refresh(entryChapterProvider.future),
                  addScaffoldWrapper: true,
                );
              },
              addScaffoldWrapper: true,
              refresh: () => ref.refresh(mangaProvider.future),
            ),
          ),
        ),
      ),
    );
  }
}
