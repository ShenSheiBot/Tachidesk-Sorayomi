// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/misc/app_utils.dart';
import '../../../../../../widgets/server_image.dart';
import '../../../../../settings/presentation/reader/widgets/reader_pinch_to_zoom/reader_pinch_to_zoom.dart';
import '../../../../../settings/presentation/reader/widgets/reader_scroll_animation_tile/reader_scroll_animation_tile.dart';
import '../../../../domain/manga/manga_model.dart';
import '../../navigation/reader_chapter_stream.dart';
import '../../navigation/reader_navigation.dart';
import '../../navigation/reader_session.dart';
import '../reader_interactive_viewer.dart';
import '../reader_stream_edge.dart';
import '../reader_wrapper.dart';
import 'anchored_slivers.dart';

/// Leading and trailing edge of a list item as fractions of the viewport.
@immutable
final class ReaderItemPosition {
  const ReaderItemPosition({
    required this.index,
    required this.itemLeadingEdge,
    required this.itemTrailingEdge,
  });

  final int index;
  final double itemLeadingEdge;
  final double itemTrailingEdge;
}

/// Pages of the whole chapter stream in one list. Item 0 and the last item
/// mark the stream edges; item `i` in between is stream page `i - 1`.
class ContinuousReaderMode extends HookConsumerWidget {
  const ContinuousReaderMode({
    super.key,
    required this.manga,
    required this.session,
    required this.initialOverlayVisible,
    required this.navigation,
    this.showReaderLayoutAnimation = false,
  });

  static const _positionEpsilon = 0.001;

  final MangaDto manga;
  final ReaderSession session;
  final ResolvedReaderNavigation navigation;
  final bool showReaderLayoutAnimation;
  final bool initialOverlayVisible;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stream = useListenableSelector(session, () => session.stream);
    // The page at scroll offset zero. A far jump re-anchors the list on its
    // target, so no item ever has to be measured before it is built. The
    // generation lets a jump re-anchor on the page that is already the anchor.
    final anchor = useState((page: session.current!, generation: 0));
    final scrollController = useMemoized(ScrollController.new, [anchor.value]);
    useEffect(() => scrollController.dispose, [scrollController]);
    final builtItems = useMemoized(() => <int, BuildContext>{});
    // Chapters whose last page was fully on screen in this view.
    final finishedChapters = useMemoized(() => <int>{});
    final pageCount = stream.pages.length;
    final isBusy = useState(false);
    final navigationState = useState(
      ReaderNavigationState(
        displayPageIndex: stream.indexOf(
          anchor.value.page.chapterId,
          anchor.value.page.pageIndex,
        )!,
        atStart: false,
        atEnd: false,
      ),
    );

    int itemOf(ReaderStreamPage page) =>
        session.stream.indexOf(page.chapterId, page.pageIndex)! + 1;
    // The stream index of the page on screen; stays right when a previous
    // chapter is inserted before it.
    int currentIndex() => itemOf(session.current!) - 1;

    void updateViewport() {
      if (!context.mounted || !scrollController.hasClients) return;
      final position = scrollController.position;
      final positions = <ReaderItemPosition>[];
      for (final MapEntry(key: index, value: itemContext)
          in builtItems.entries) {
        final box = itemContext.findRenderObject();
        if (box is! RenderBox || !box.attached || !box.hasSize) continue;
        final viewport = RenderAbstractViewport.maybeOf(box);
        if (viewport == null) continue;
        final leading =
            (viewport.getOffsetToReveal(box, 0).offset - position.pixels) /
                position.viewportDimension;
        final extent =
            navigation.axis == Axis.vertical ? box.size.height : box.size.width;
        positions.add(ReaderItemPosition(
          index: index,
          itemLeadingEdge: leading,
          itemTrailingEdge: leading + extent / position.viewportDimension,
        ));
      }
      if (positions.isEmpty) return;
      final pages = session.stream.pages;
      navigationState.value = projectNavigationState(
        positions: positions,
        pageCount: pages.length,
        previous: navigationState.value.copyWith(
          displayPageIndex: currentIndex(),
        ),
      );
      // A short last page may never be the most visible one before the next
      // chapter takes over. Reading on past it whole still finishes it.
      final displayed = pages[navigationState.value.displayPageIndex];
      final chapterIds = session.stream.chapterIds;
      for (final position in positions) {
        if (position.index < 1 || position.index > pages.length) continue;
        final page = pages[position.index - 1];
        final isLast =
            page.pageIndex == session.stream.pageCount(page.chapterId) - 1;
        if (isLast &&
            chapterIds.indexOf(displayed.chapterId) >
                chapterIds.indexOf(page.chapterId) &&
            position.itemLeadingEdge >= -_positionEpsilon &&
            position.itemTrailingEdge <= 1 + _positionEpsilon &&
            finishedChapters.add(page.chapterId)) {
          session.show(page);
        }
      }
      session.show(displayed);
    }

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) => updateViewport());
      return null;
    });

    final isAnimationEnabled =
        ref.read(readerScrollAnimationProvider).ifNull(true);
    final isPinchToZoomEnabled = ref.read(pinchToZoomProvider).ifNull(true);

    /// Brings [item] on screen with its leading edge at the top, or with its
    /// trailing edge at the bottom when [alignEnd] is set.
    Future<void> scrollToItem(
      int item, {
      required bool animate,
      bool alignEnd = false,
    }) async {
      isBusy.value = true;
      try {
        final itemContext = builtItems[item];
        if (itemContext != null && itemContext.mounted) {
          await Scrollable.ensureVisible(
            itemContext,
            alignment: alignEnd ? 1 : 0,
            duration:
                animate ? const Duration(milliseconds: 200) : Duration.zero,
            curve: Curves.easeOut,
          );
        } else if (item >= 1 && item <= session.stream.pages.length) {
          anchor.value = (
            page: session.stream.pages[item - 1],
            generation: anchor.value.generation + 1,
          );
          await WidgetsBinding.instance.endOfFrame;
        }
      } finally {
        if (context.mounted) {
          isBusy.value = false;
          updateViewport();
        }
      }
    }

    final stepPage = useCallback<ReaderPageStep>((direction) async {
      if (session.stream.pages.isEmpty || !scrollController.hasClients) {
        return;
      }
      final state = navigationState.value;
      final atEdge =
          direction == ReadingDirection.forward ? state.atEnd : state.atStart;
      if (atEdge) {
        if (!await session.extend(direction)) {
          return;
        }
        await WidgetsBinding.instance.endOfFrame;
        if (!context.mounted) return;
        updateViewport();
      }
      await scrollToItem(
        targetItemForStep(
          direction: direction,
          state: navigationState.value.copyWith(
            displayPageIndex: currentIndex(),
          ),
          pageCount: session.stream.pages.length,
        ),
        animate: isAnimationEnabled,
        // Stepping back shows the end of the previous page, the part read
        // last, and moves past a page shorter than the screen.
        alignEnd: direction == ReadingDirection.backward,
      );
    }, [isAnimationEnabled, session, scrollController]);

    final jumpToPage = useCallback<ReaderPageJump>((pageIndex) async {
      final index =
          session.stream.indexOf(session.current!.chapterId, pageIndex);
      if (index != null) await scrollToItem(index + 1, animate: false);
    }, [session, scrollController]);

    final changeChapter = useCallback<ReaderChapterChange>((direction) async {
      final start = await session.chapterStart(direction);
      if (start == null || !context.mounted) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!context.mounted) return;
      await scrollToItem(itemOf(start), animate: false);
    }, [session, scrollController]);

    bool trackUserScrolling(ScrollNotification notification) {
      if (notification.depth != 0) return false;
      if (notification is ScrollStartNotification &&
          notification.dragDetails != null) {
        isBusy.value = true;
      } else if (notification is ScrollEndNotification) {
        isBusy.value = false;
      }
      updateViewport();
      return false;
    }

    Widget buildItem(BuildContext context, int item) {
      final Widget child;
      if (item == 0 || item == pageCount + 1) {
        child = SizedBox(
          height: navigation.axis == Axis.vertical ? context.height * .5 : null,
          width: navigation.axis == Axis.horizontal ? context.width * .5 : null,
          child: ReaderStreamEdgeIndicator(
            session: session,
            direction: item == 0
                ? ReadingDirection.backward
                : ReadingDirection.forward,
          ),
        );
      } else {
        final page = stream.pages[item - 1];
        child = ServerImage(
          key: ValueKey(
            'continuous-page-${page.chapterId}-${page.pageIndex}-${page.url}',
          ),
          showReloadButton: true,
          // A fading placeholder still takes up space in the image
          // stack. Drop it as soon as a vertical page is decoded.
          fadeOutDuration: navigation.axis == Axis.vertical
              ? Duration.zero
              : const Duration(milliseconds: 1000),
          fit: navigation.axis == Axis.vertical
              ? BoxFit.fitWidth
              : BoxFit.fitHeight,
          appendApiToUrl: false,
          imageUrl: page.url,
          progressIndicatorBuilder: (_, __, downloadProgress) => Center(
            child: CircularProgressIndicator(
              value: downloadProgress.progress,
            ),
          ),
          wrapper: (child) => SizedBox(
            height:
                navigation.axis == Axis.vertical ? context.height * .7 : null,
            width:
                navigation.axis == Axis.horizontal ? context.width * .7 : null,
            child: child,
          ),
        );
      }
      return _TrackedItem(index: item, items: builtItems, child: child);
    }

    Widget buildList() => NotificationListener<ScrollNotification>(
          onNotification: trackUserScrolling,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (notification) {
              if (notification.depth == 0) updateViewport();
              return false;
            },
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: CustomScrollView(
                key: ObjectKey(scrollController),
                controller: scrollController,
                center: readerAnchorSliverKey,
                scrollDirection: navigation.axis,
                reverse: navigation.pageViewReverse,
                scrollCacheExtent: const ScrollCacheExtent.viewport(2),
                slivers: anchoredSlivers(
                  itemCount: pageCount + 2,
                  anchor: stream.indexOf(
                        anchor.value.page.chapterId,
                        anchor.value.page.pageIndex,
                      )! +
                      1,
                  itemBuilder: buildItem,
                  sliver: (delegate, {key}) =>
                      SliverList(key: key, delegate: delegate),
                ),
              ),
            ),
          ),
        );

    return ReaderWrapper(
      navigation: navigation,
      manga: manga,
      session: session,
      showReaderLayoutAnimation: showReaderLayoutAnimation,
      isBusy: isBusy,
      initialOverlayVisible: initialOverlayVisible,
      onStepPage: stepPage,
      onJumpToPage: jumpToPage,
      onChangeChapter: changeChapter,
      childBuilder: (_) => AppUtils.wrapOn(
        !kIsWeb &&
                (Platform.isAndroid || Platform.isIOS) &&
                isPinchToZoomEnabled
            ? (child) => ReaderInteractiveViewer(child: child)
            : null,
        buildList(),
      ),
    );
  }

  @visibleForTesting
  static int targetItemForStep({
    required ReadingDirection direction,
    required ReaderNavigationState state,
    required int pageCount,
  }) {
    final lastPageIndex = pageCount - 1;
    return switch (direction) {
      ReadingDirection.forward => state.atStart
          ? 1
          : state.displayPageIndex < lastPageIndex
              ? state.displayPageIndex + 2
              : pageCount + 1,
      ReadingDirection.backward => state.atEnd
          ? pageCount
          : state.displayPageIndex > 0
              ? state.displayPageIndex
              : 0,
    };
  }

  @visibleForTesting
  static ReaderNavigationState projectNavigationState({
    required Iterable<ReaderItemPosition> positions,
    required int pageCount,
    required ReaderNavigationState previous,
  }) {
    if (pageCount <= 0) {
      return previous.copyWith(
        displayPageIndex: 0,
        atStart: true,
        atEnd: true,
      );
    }

    ReaderItemPosition? startSentinel;
    ReaderItemPosition? endSentinel;
    ReaderItemPosition? mostVisiblePage;
    var mostVisibleArea = -1.0;

    for (final position in positions) {
      if (position.index == 0) {
        startSentinel = position;
        continue;
      }
      if (position.index == pageCount + 1) {
        endSentinel = position;
        continue;
      }
      if (position.index < 1 || position.index > pageCount) continue;

      final visibleArea = _visibleArea(position);
      final shouldReplace = visibleArea > mostVisibleArea ||
          (visibleArea == mostVisibleArea &&
              position.index - 1 == previous.displayPageIndex);
      if (shouldReplace) {
        mostVisibleArea = visibleArea;
        mostVisiblePage = position;
      }
    }

    return previous.copyWith(
      displayPageIndex:
          mostVisiblePage?.index == null ? null : mostVisiblePage!.index - 1,
      atStart: startSentinel != null &&
          startSentinel.itemLeadingEdge >= -_positionEpsilon,
      atEnd: endSentinel != null &&
          endSentinel.itemTrailingEdge <= 1 + _positionEpsilon,
    );
  }

  static double _visibleArea(ReaderItemPosition position) {
    final leading = position.itemLeadingEdge.clamp(0.0, 1.0);
    final trailing = position.itemTrailingEdge.clamp(0.0, 1.0);
    return (trailing - leading).clamp(0.0, 1.0);
  }
}

/// Registers the context of a built list item so its on-screen position can
/// be measured and it can be scrolled into view.
class _TrackedItem extends StatefulWidget {
  const _TrackedItem({
    required this.index,
    required this.items,
    required this.child,
  });

  final int index;
  final Map<int, BuildContext> items;
  final Widget child;

  @override
  State<_TrackedItem> createState() => _TrackedItemState();
}

class _TrackedItemState extends State<_TrackedItem> {
  @override
  Widget build(BuildContext context) {
    widget.items[widget.index] = context;
    return widget.child;
  }

  @override
  void didUpdateWidget(_TrackedItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index &&
        oldWidget.items[oldWidget.index] == context) {
      oldWidget.items.remove(oldWidget.index);
    }
  }

  @override
  void dispose() {
    if (widget.items[widget.index] == context) {
      widget.items.remove(widget.index);
    }
    super.dispose();
  }
}
