// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../../../constants/enum.dart';

enum ReadingDirection { backward, forward }

int resolveInitialReaderPage({
  required int pageCount,
  required int lastPageRead,
  required bool isChapterRead,
}) {
  if (pageCount <= 0) return 0;
  // A chapter marked unread after it was finished starts over instead of
  // opening on its last page and immediately completing again.
  if (isChapterRead || lastPageRead >= pageCount - 1) return 0;
  return lastPageRead.clamp(0, pageCount - 1).toInt();
}

sealed class ReaderCommand {
  const ReaderCommand();
}

final class StepReaderPage extends ReaderCommand {
  const StepReaderPage(this.direction);

  final ReadingDirection direction;
}

/// Jumps to the first page of the adjacent chapter.
final class ChangeReaderChapter extends ReaderCommand {
  const ChangeReaderChapter(this.direction);

  final ReadingDirection direction;
}

final class JumpToReaderPage extends ReaderCommand {
  const JumpToReaderPage(this.index);

  final int index;
}

/// Moves one page in [direction], continuing into a neighbor chapter.
typedef ReaderPageStep = Future<void> Function(ReadingDirection direction);

/// Moves to page [index] of the chapter on screen.
typedef ReaderPageJump = Future<void> Function(int index);
typedef ReaderChapterChange = Future<void> Function(
  ReadingDirection direction,
);

/// What a continuous reader view shows: the most visible stream page and
/// whether either end of the list is on screen.
final class ReaderNavigationState {
  const ReaderNavigationState({
    required this.displayPageIndex,
    required this.atStart,
    required this.atEnd,
  });

  final int displayPageIndex;
  final bool atStart;
  final bool atEnd;

  ReaderNavigationState copyWith({
    int? displayPageIndex,
    bool? atStart,
    bool? atEnd,
  }) =>
      ReaderNavigationState(
        displayPageIndex: displayPageIndex ?? this.displayPageIndex,
        atStart: atStart ?? this.atStart,
        atEnd: atEnd ?? this.atEnd,
      );

  @override
  bool operator ==(Object other) =>
      other is ReaderNavigationState &&
      other.displayPageIndex == displayPageIndex &&
      other.atStart == atStart &&
      other.atEnd == atEnd;

  @override
  int get hashCode => Object.hash(displayPageIndex, atStart, atEnd);
}

final class ReaderNavigationBindings {
  const ReaderNavigationBindings({
    required this.isBusy,
    required this.stepPage,
    required this.jumpToPage,
    required this.changeChapter,
  });

  /// True while the view scrolls; page steps wait until it settles.
  final ValueListenable<bool> isBusy;
  final ReaderPageStep stepPage;
  final ReaderPageJump jumpToPage;
  final ReaderChapterChange changeChapter;
}

final class ReaderNavigationCoordinator {
  bool _isExecuting = false;
  bool _isDisposed = false;
  final ListQueue<_QueuedReaderCommand> _pending = ListQueue();
  final Set<VoidCallback> _cancelIdleWaits = {};

  bool get isExecuting => _isExecuting;

  Future<void> dispatch(
    ReaderCommand command,
    ReaderNavigationBindings bindings,
  ) async {
    if (_isDisposed) return;
    _enqueue(_QueuedReaderCommand(command, bindings));

    if (_isExecuting) return;

    _isExecuting = true;

    try {
      while (!_isDisposed && _pending.isNotEmpty) {
        final queued = _pending.removeFirst();
        await _execute(queued.command, queued.bindings);
      }
    } finally {
      _isExecuting = false;
    }
  }

  void _enqueue(_QueuedReaderCommand queued) {
    if (queued.command is ChangeReaderChapter) {
      _pending
        ..clear()
        ..add(queued);
      return;
    }
    if (_pending.any((item) => item.command is ChangeReaderChapter)) return;

    if (queued.command is JumpToReaderPage) {
      _pending
        ..clear()
        ..add(queued);
      return;
    }

    _pending.add(queued);
  }

  Future<void> _execute(
    ReaderCommand command,
    ReaderNavigationBindings bindings,
  ) async {
    switch (command) {
      case StepReaderPage(:final direction):
        if (!await _waitUntilIdle(bindings.isBusy)) return;
        if (_isDisposed) return;
        if (_pending.any((item) => item.command is ChangeReaderChapter)) return;
        await bindings.stepPage(direction);
      case ChangeReaderChapter(:final direction):
        await bindings.changeChapter(direction);
      case JumpToReaderPage(:final index):
        await bindings.jumpToPage(index);
    }
  }

  Future<bool> _waitUntilIdle(ValueListenable<bool> isBusy) async {
    if (!isBusy.value) return true;

    final completer = Completer<bool>();
    late VoidCallback listener;
    late VoidCallback cancel;

    listener = () {
      if (!isBusy.value && !completer.isCompleted) {
        completer.complete(true);
      }
    };
    cancel = () {
      if (!completer.isCompleted) completer.complete(false);
    };

    _cancelIdleWaits.add(cancel);
    isBusy.addListener(listener);
    listener();
    try {
      return await completer.future;
    } finally {
      isBusy.removeListener(listener);
      _cancelIdleWaits.remove(cancel);
    }
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    for (final cancel in _cancelIdleWaits.toList()) {
      cancel();
    }
    _cancelIdleWaits.clear();
    _pending.clear();
  }
}

final class ResolvedReaderNavigation {
  const ResolvedReaderNavigation._(this.mode);

  factory ResolvedReaderNavigation.fromMode(ReaderMode mode) =>
      ResolvedReaderNavigation._(
        mode == ReaderMode.defaultReader ? ReaderMode.webtoon : mode,
      );

  final ReaderMode mode;

  static ReaderMode resolveMode({
    required ReaderMode? mangaReaderMode,
    required ReaderMode? defaultReaderMode,
  }) {
    if (mangaReaderMode == null ||
        mangaReaderMode == ReaderMode.defaultReader) {
      final resolvedDefault = defaultReaderMode ?? ReaderMode.webtoon;
      return resolvedDefault == ReaderMode.defaultReader
          ? ReaderMode.webtoon
          : resolvedDefault;
    }
    return mangaReaderMode;
  }

  Axis get axis => switch (mode) {
        ReaderMode.singleHorizontalLTR ||
        ReaderMode.singleHorizontalRTL ||
        ReaderMode.continuousHorizontalLTR ||
        ReaderMode.continuousHorizontalRTL =>
          Axis.horizontal,
        ReaderMode.singleVertical ||
        ReaderMode.continuousVertical ||
        ReaderMode.webtoon ||
        ReaderMode.defaultReader =>
          Axis.vertical,
      };

  bool get isHorizontalRtl => switch (mode) {
        ReaderMode.singleHorizontalRTL ||
        ReaderMode.continuousHorizontalRTL =>
          true,
        _ => false,
      };

  bool get pageViewReverse => isHorizontalRtl;
  bool get sliderInverted => isHorizontalRtl;

  TextDirection get controlTextDirection =>
      isHorizontalRtl ? TextDirection.rtl : TextDirection.ltr;

  AxisDirection get forwardControlDirection => switch (axis) {
        Axis.horizontal =>
          isHorizontalRtl ? AxisDirection.left : AxisDirection.right,
        Axis.vertical => AxisDirection.down,
      };

  AxisDirection get backwardControlDirection =>
      _opposite(forwardControlDirection);

  ReadingDirection directionForControl(AxisDirection direction) {
    if (direction == forwardControlDirection) return ReadingDirection.forward;
    if (direction == backwardControlDirection) {
      return ReadingDirection.backward;
    }
    throw ArgumentError.value(
      direction,
      'direction',
      'Direction must be on the reader axis',
    );
  }

  static AxisDirection _opposite(AxisDirection direction) =>
      switch (direction) {
        AxisDirection.up => AxisDirection.down,
        AxisDirection.right => AxisDirection.left,
        AxisDirection.down => AxisDirection.up,
        AxisDirection.left => AxisDirection.right,
      };
}

final class _QueuedReaderCommand {
  const _QueuedReaderCommand(this.command, this.bindings);

  final ReaderCommand command;
  final ReaderNavigationBindings bindings;
}
