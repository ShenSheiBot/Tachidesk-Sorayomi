// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../../../constants/app_constants.dart';
import '../../../../../../utils/extensions/cache_manager_extensions.dart';
import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/misc/app_utils.dart';
import '../../../../../../widgets/custom_circular_progress_indicator.dart';
import '../../../../../../widgets/server_image.dart';
import '../../../../../settings/presentation/reader/widgets/reader_scroll_animation_tile/reader_scroll_animation_tile.dart';
import '../../../../domain/manga/manga_model.dart';
import '../../navigation/reader_navigation.dart';
import '../../navigation/reader_session.dart';
import '../reader_interactive_viewer.dart';
import '../reader_page_scroll_listener.dart';
import '../reader_wrapper.dart';
import 'anchored_slivers.dart';

class SinglePageReaderMode extends HookConsumerWidget {
  const SinglePageReaderMode({
    super.key,
    required this.manga,
    required this.session,
    required this.initialOverlayVisible,
    required this.navigation,
    this.showReaderLayoutAnimation = false,
  });

  final MangaDto manga;
  final ReaderSession session;
  final ResolvedReaderNavigation navigation;
  final bool showReaderLayoutAnimation;
  final bool initialOverlayVisible;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cacheManager = useMemoized(() => DefaultCacheManager());
    final stream = useListenableSelector(session, () => session.stream);
    final current = useListenableSelector(session, () => session.current!);
    // Scroll offset zero is this page for as long as the view is mounted.
    final anchor = useMemoized(() => current);
    final scrollController = useScrollController();
    final viewportExtent = useRef<double?>(null);
    final isBusy = useState(false);

    int anchorIndex() =>
        session.stream.indexOf(anchor.chapterId, anchor.pageIndex)!;
    int currentIndex() => session.stream
        .indexOf(session.current!.chapterId, session.current!.pageIndex)!;
    double offsetOf(int index) =>
        (index - anchorIndex()) * scrollController.position.viewportDimension;

    useEffect(() {
      final index = stream.indexOf(current.chapterId, current.pageIndex)!;
      for (final target in [index - 1, index + 1, index + 2]) {
        if (target < 0 || target >= stream.pages.length) continue;
        cacheManager.getServerFile(
          ref,
          stream.pages[target].url,
          appendApiToUrl: false,
        );
      }
      return null;
    }, [current, stream]);

    final isAnimationEnabled =
        ref.read(readerScrollAnimationProvider).ifNull(true);

    Future<void> moveTo(int index, {required bool animate}) async {
      isBusy.value = true;
      try {
        if (animate) {
          await scrollController.animateTo(
            offsetOf(index),
            duration: kDuration,
            curve: kCurve,
          );
        } else {
          scrollController.jumpTo(offsetOf(index));
          await WidgetsBinding.instance.endOfFrame;
        }
      } finally {
        if (context.mounted) {
          isBusy.value = false;
        }
      }
    }

    final stepPage = useCallback<ReaderPageStep>((direction) async {
      if (!scrollController.hasClients) return;
      final delta = direction == ReadingDirection.forward ? 1 : -1;
      var target = currentIndex() + delta;
      if (target < 0 || target >= session.stream.pages.length) {
        if (!await session.extend(direction)) {
          return;
        }
        // Let the added pages lay out before scrolling onto them.
        await WidgetsBinding.instance.endOfFrame;
        if (!context.mounted) return;
        target = currentIndex() + delta;
      }
      await moveTo(target, animate: isAnimationEnabled);
    }, [isAnimationEnabled, session]);

    final jumpToPage = useCallback<ReaderPageJump>((pageIndex) async {
      if (!scrollController.hasClients) return;
      final target =
          session.stream.indexOf(session.current!.chapterId, pageIndex);
      if (target != null) await moveTo(target, animate: false);
    }, [session]);

    final changeChapter = useCallback<ReaderChapterChange>((direction) async {
      final start = await session.chapterStart(direction);
      if (start == null || !context.mounted) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!context.mounted || !scrollController.hasClients) return;
      await moveTo(
        session.stream.indexOf(start.chapterId, start.pageIndex)!,
        animate: false,
      );
    }, [session]);

    bool onMetrics(ScrollMetricsNotification notification) {
      if (notification.depth != 0) return false;
      final extent = notification.metrics.viewportDimension;
      final previousExtent = viewportExtent.value;
      viewportExtent.value = extent;
      // Keep the page on screen when the window is resized or rotated.
      if (previousExtent != null && previousExtent != extent) {
        final index = currentIndex();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (scrollController.hasClients) {
            scrollController.jumpTo(offsetOf(index));
          }
        });
      }
      return false;
    }

    bool onScroll(ScrollNotification notification) {
      if (notification.depth != 0) return false;
      if (notification is ScrollStartNotification &&
          notification.dragDetails != null) {
        isBusy.value = true;
      } else if (notification is ScrollEndNotification) {
        isBusy.value = false;
      } else if (notification is ScrollUpdateNotification &&
          notification.metrics.viewportDimension > 0) {
        final metrics = notification.metrics;
        final index = (anchorIndex() +
                (metrics.pixels / metrics.viewportDimension).round())
            .clamp(0, session.stream.pages.length - 1);
        session.show(session.stream.pages[index]);
      }
      return false;
    }

    Widget buildPage(
      BuildContext context,
      int index,
      ValueChanged<ReaderCommand> onCommand,
    ) {
      final page = stream.pages[index];
      final image = ServerImage(
        key: ValueKey(
          'single-page-${page.chapterId}-${page.pageIndex}-${page.url}',
        ),
        showReloadButton: true,
        fit: BoxFit.contain,
        size: Size.fromHeight(context.height),
        appendApiToUrl: false,
        imageUrl: page.url,
        progressIndicatorBuilder: (context, url, downloadProgress) =>
            CenterSorayomiShimmerIndicator(value: downloadProgress.progress),
      );
      return ReaderPageScrollListener(
        onCommand: onCommand,
        child: AppUtils.wrapOn(
          !kIsWeb && (Platform.isAndroid || Platform.isIOS)
              ? (child) => ReaderInteractiveViewer(child: child)
              : null,
          image,
        ),
      );
    }

    return ReaderWrapper(
      navigation: navigation,
      manga: manga,
      session: session,
      isBusy: isBusy,
      initialOverlayVisible: initialOverlayVisible,
      onStepPage: stepPage,
      onJumpToPage: jumpToPage,
      onChangeChapter: changeChapter,
      showReaderLayoutAnimation: showReaderLayoutAnimation,
      childBuilder: (onCommand) => NotificationListener<ScrollNotification>(
        onNotification: onScroll,
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: onMetrics,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: CustomScrollView(
              controller: scrollController,
              center: readerAnchorSliverKey,
              scrollDirection: navigation.axis,
              reverse: navigation.pageViewReverse,
              scrollCacheExtent: const ScrollCacheExtent.viewport(1),
              physics: const PageScrollPhysics(
                parent: BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
              ),
              slivers: anchoredSlivers(
                itemCount: stream.pages.length,
                anchor: stream.indexOf(anchor.chapterId, anchor.pageIndex)!,
                itemBuilder: (context, index) =>
                    buildPage(context, index, onCommand),
                sliver: (delegate, {key}) =>
                    SliverFillViewport(key: key, delegate: delegate),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
