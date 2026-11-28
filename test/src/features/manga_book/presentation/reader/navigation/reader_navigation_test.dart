import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tachidesk_sorayomi/src/constants/enum.dart';
import 'package:tachidesk_sorayomi/src/features/manga_book/presentation/reader/navigation/reader_navigation.dart';

void main() {
  group('resolveInitialReaderPage', () {
    test('starts over a chapter marked unread at its last page', () {
      expect(
        resolveInitialReaderPage(
          pageCount: 24,
          lastPageRead: 23,
          isChapterRead: false,
        ),
        0,
      );
    });

    test('restores saved progress during a normal entry', () {
      expect(
        resolveInitialReaderPage(
          pageCount: 24,
          lastPageRead: 7,
          isChapterRead: false,
        ),
        7,
      );
    });

    test('opens a completed chapter at the first page normally', () {
      expect(
        resolveInitialReaderPage(
          pageCount: 24,
          lastPageRead: 12,
          isChapterRead: true,
        ),
        0,
      );
    });

    test('starts over when saved progress is outside the chapter', () {
      expect(
        resolveInitialReaderPage(
          pageCount: 4,
          lastPageRead: 99,
          isChapterRead: false,
        ),
        0,
      );
      expect(
        resolveInitialReaderPage(
          pageCount: 4,
          lastPageRead: -1,
          isChapterRead: false,
        ),
        0,
      );
    });

    test('keeps an empty chapter at page zero', () {
      expect(
        resolveInitialReaderPage(
          pageCount: 0,
          lastPageRead: 10,
          isChapterRead: true,
        ),
        0,
      );
    });
  });

  group('ResolvedReaderNavigation', () {
    test('resolveMode uses each explicit manga reader mode', () {
      for (final mode in ReaderMode.values.where(
        (mode) => mode != ReaderMode.defaultReader,
      )) {
        expect(
          ResolvedReaderNavigation.resolveMode(
            mangaReaderMode: mode,
            defaultReaderMode: ReaderMode.singleVertical,
          ),
          mode,
          reason: '$mode should override the default reader mode',
        );
      }
    });

    test('resolveMode resolves null and default manga modes from defaults', () {
      for (final mangaMode in <ReaderMode?>[
        null,
        ReaderMode.defaultReader,
      ]) {
        for (final defaultMode in <ReaderMode?>[
          null,
          ...ReaderMode.values,
        ]) {
          final expected =
              defaultMode == null || defaultMode == ReaderMode.defaultReader
                  ? ReaderMode.webtoon
                  : defaultMode;

          expect(
            ResolvedReaderNavigation.resolveMode(
              mangaReaderMode: mangaMode,
              defaultReaderMode: defaultMode,
            ),
            expected,
            reason: 'manga=$mangaMode, default=$defaultMode',
          );
        }
      }
    });

    for (final expectation in _modeExpectations) {
      test('${expectation.inputMode} exposes consistent navigation values', () {
        final navigation = ResolvedReaderNavigation.fromMode(
          expectation.inputMode,
        );

        expect(navigation.mode, expectation.resolvedMode);
        expect(navigation.axis, expectation.axis);
        expect(navigation.isHorizontalRtl, expectation.isHorizontalRtl);
        expect(navigation.pageViewReverse, expectation.isHorizontalRtl);
        expect(navigation.sliderInverted, expectation.isHorizontalRtl);
        expect(
          navigation.controlTextDirection,
          expectation.isHorizontalRtl ? TextDirection.rtl : TextDirection.ltr,
        );
        expect(
          navigation.forwardControlDirection,
          expectation.forwardControlDirection,
        );
        expect(
          navigation.backwardControlDirection,
          expectation.backwardControlDirection,
        );
        expect(
          navigation.directionForControl(
            expectation.forwardControlDirection,
          ),
          ReadingDirection.forward,
        );
        expect(
          navigation.directionForControl(
            expectation.backwardControlDirection,
          ),
          ReadingDirection.backward,
        );

        final offAxisDirections = expectation.axis == Axis.horizontal
            ? const [AxisDirection.up, AxisDirection.down]
            : const [AxisDirection.left, AxisDirection.right];
        for (final direction in offAxisDirections) {
          expect(
            () => navigation.directionForControl(direction),
            throwsA(
              isA<ArgumentError>()
                  .having((error) => error.name, 'name', 'direction')
                  .having((error) => error.invalidValue, 'value', direction),
            ),
          );
        }
      });
    }
  });

  group('ReaderNavigationCoordinator', () {
    test('busy to idle executes the waiting page command exactly once',
        () async {
      final coordinator = ReaderNavigationCoordinator();
      final state = ValueNotifier(true);
      final steppedDirections = <ReadingDirection>[];
      final bindings = _bindings(
        state,
        stepPage: (direction) async => steppedDirections.add(direction),
      );

      final firstDispatch = coordinator.dispatch(
        const StepReaderPage(ReadingDirection.forward),
        bindings,
      );
      expect(coordinator.isExecuting, isTrue);
      expect(steppedDirections, isEmpty);

      state.value = false;
      await firstDispatch;

      expect(steppedDirections, [ReadingDirection.forward]);
      expect(coordinator.isExecuting, isFalse);
    });

    test('while busy preserves distinct page commands in order', () async {
      final coordinator = ReaderNavigationCoordinator();
      final state = ValueNotifier(true);
      final steppedDirections = <ReadingDirection>[];
      final bindings = _bindings(
        state,
        stepPage: (direction) async => steppedDirections.add(direction),
      );

      final firstDispatch = coordinator.dispatch(
        const StepReaderPage(ReadingDirection.forward),
        bindings,
      );

      await coordinator.dispatch(
        const StepReaderPage(ReadingDirection.forward),
        bindings,
      );
      await coordinator.dispatch(
        const StepReaderPage(ReadingDirection.backward),
        bindings,
      );
      expect(steppedDirections, isEmpty);

      state.value = false;
      await firstDispatch;

      expect(steppedDirections, [
        ReadingDirection.forward,
        ReadingDirection.forward,
        ReadingDirection.backward,
      ]);
      expect(coordinator.isExecuting, isFalse);
    });

    test('a queued chapter change drops the page commands around it', () async {
      final coordinator = ReaderNavigationCoordinator();
      final state = ValueNotifier(true);
      final chapterDirections = <ReadingDirection>[];
      final steppedDirections = <ReadingDirection>[];
      final bindings = _bindings(
        state,
        stepPage: (direction) async => steppedDirections.add(direction),
        changeChapter: (direction) async => chapterDirections.add(direction),
      );

      final firstDispatch = coordinator.dispatch(
        const StepReaderPage(ReadingDirection.forward),
        bindings,
      );
      await coordinator.dispatch(
        const ChangeReaderChapter(ReadingDirection.forward),
        bindings,
      );
      await coordinator.dispatch(
        const StepReaderPage(ReadingDirection.backward),
        bindings,
      );

      state.value = false;
      await firstDispatch;

      expect(steppedDirections, isEmpty);
      expect(chapterDirections, [ReadingDirection.forward]);
    });

    test('commands after a completed chapter change still run', () async {
      final coordinator = ReaderNavigationCoordinator();
      final state = ValueNotifier(false);
      final events = <String>[];
      final bindings = _bindings(
        state,
        stepPage: (direction) async => events.add('step ${direction.name}'),
        changeChapter: (direction) async =>
            events.add('chapter ${direction.name}'),
      );

      await coordinator.dispatch(
        const ChangeReaderChapter(ReadingDirection.backward),
        bindings,
      );
      await coordinator.dispatch(
        const StepReaderPage(ReadingDirection.forward),
        bindings,
      );
      await coordinator.dispatch(
        const ChangeReaderChapter(ReadingDirection.forward),
        bindings,
      );

      expect(events, [
        'chapter backward',
        'step forward',
        'chapter forward',
      ]);
    });

    test('jumps to the requested page', () async {
      final coordinator = ReaderNavigationCoordinator();
      final state = ValueNotifier(true);
      final jumpedIndexes = <int>[];
      var stepCalls = 0;
      final bindings = _bindings(
        state,
        stepPage: (_) async => stepCalls++,
        jumpToPage: (index) async => jumpedIndexes.add(index),
      );

      await coordinator.dispatch(const JumpToReaderPage(17), bindings);

      expect(jumpedIndexes, [17]);
      expect(stepCalls, 0);
      expect(coordinator.isExecuting, isFalse);
    });

    test('dispose cancels an idle wait and ignores later commands', () async {
      final coordinator = ReaderNavigationCoordinator();
      final state = ValueNotifier(true);
      var stepCalls = 0;
      var jumpCalls = 0;
      final bindings = _bindings(
        state,
        stepPage: (_) async => stepCalls++,
        jumpToPage: (_) async => jumpCalls++,
      );

      final waitingDispatch = coordinator.dispatch(
        const StepReaderPage(ReadingDirection.forward),
        bindings,
      );
      expect(coordinator.isExecuting, isTrue);

      coordinator.dispose();
      coordinator.dispose();
      await waitingDispatch;
      await coordinator.dispatch(const JumpToReaderPage(4), bindings);

      expect(stepCalls, 0);
      expect(jumpCalls, 0);
      expect(coordinator.isExecuting, isFalse);
    });
  });
}

ReaderNavigationBindings _bindings(
  ValueNotifier<bool> state, {
  ReaderPageStep? stepPage,
  ReaderPageJump? jumpToPage,
  ReaderChapterChange? changeChapter,
}) =>
    ReaderNavigationBindings(
      isBusy: state,
      stepPage: stepPage ?? (_) async {},
      jumpToPage: jumpToPage ?? (_) async {},
      changeChapter: changeChapter ?? (_) async {},
    );

final class _ModeExpectation {
  const _ModeExpectation({
    required this.inputMode,
    required this.resolvedMode,
    required this.axis,
    required this.isHorizontalRtl,
    required this.forwardControlDirection,
    required this.backwardControlDirection,
  });

  final ReaderMode inputMode;
  final ReaderMode resolvedMode;
  final Axis axis;
  final bool isHorizontalRtl;
  final AxisDirection forwardControlDirection;
  final AxisDirection backwardControlDirection;
}

const _modeExpectations = [
  _ModeExpectation(
    inputMode: ReaderMode.defaultReader,
    resolvedMode: ReaderMode.webtoon,
    axis: Axis.vertical,
    isHorizontalRtl: false,
    forwardControlDirection: AxisDirection.down,
    backwardControlDirection: AxisDirection.up,
  ),
  _ModeExpectation(
    inputMode: ReaderMode.continuousVertical,
    resolvedMode: ReaderMode.continuousVertical,
    axis: Axis.vertical,
    isHorizontalRtl: false,
    forwardControlDirection: AxisDirection.down,
    backwardControlDirection: AxisDirection.up,
  ),
  _ModeExpectation(
    inputMode: ReaderMode.singleHorizontalLTR,
    resolvedMode: ReaderMode.singleHorizontalLTR,
    axis: Axis.horizontal,
    isHorizontalRtl: false,
    forwardControlDirection: AxisDirection.right,
    backwardControlDirection: AxisDirection.left,
  ),
  _ModeExpectation(
    inputMode: ReaderMode.singleHorizontalRTL,
    resolvedMode: ReaderMode.singleHorizontalRTL,
    axis: Axis.horizontal,
    isHorizontalRtl: true,
    forwardControlDirection: AxisDirection.left,
    backwardControlDirection: AxisDirection.right,
  ),
  _ModeExpectation(
    inputMode: ReaderMode.continuousHorizontalLTR,
    resolvedMode: ReaderMode.continuousHorizontalLTR,
    axis: Axis.horizontal,
    isHorizontalRtl: false,
    forwardControlDirection: AxisDirection.right,
    backwardControlDirection: AxisDirection.left,
  ),
  _ModeExpectation(
    inputMode: ReaderMode.continuousHorizontalRTL,
    resolvedMode: ReaderMode.continuousHorizontalRTL,
    axis: Axis.horizontal,
    isHorizontalRtl: true,
    forwardControlDirection: AxisDirection.left,
    backwardControlDirection: AxisDirection.right,
  ),
  _ModeExpectation(
    inputMode: ReaderMode.singleVertical,
    resolvedMode: ReaderMode.singleVertical,
    axis: Axis.vertical,
    isHorizontalRtl: false,
    forwardControlDirection: AxisDirection.down,
    backwardControlDirection: AxisDirection.up,
  ),
  _ModeExpectation(
    inputMode: ReaderMode.webtoon,
    resolvedMode: ReaderMode.webtoon,
    axis: Axis.vertical,
    isHorizontalRtl: false,
    forwardControlDirection: AxisDirection.down,
    backwardControlDirection: AxisDirection.up,
  ),
];
