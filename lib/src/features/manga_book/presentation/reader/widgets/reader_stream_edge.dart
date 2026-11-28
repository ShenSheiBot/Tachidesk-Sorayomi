// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../../../utils/extensions/custom_extensions.dart';
import '../navigation/reader_navigation.dart';
import '../navigation/reader_session.dart';

/// What lies beyond the loaded chapters in [direction]: more pages loading,
/// a failed load that can be retried, or the end of the manga.
class ReaderStreamEdgeIndicator extends HookWidget {
  const ReaderStreamEdgeIndicator({
    super.key,
    required this.session,
    required this.direction,
  });

  final ReaderSession session;
  final ReadingDirection direction;

  @override
  Widget build(BuildContext context) {
    final edge = useListenableSelector(session, () => session.edge(direction));
    return Center(
      child: switch (edge) {
        ReaderStreamEdge.exhausted => Text(
            direction == ReadingDirection.forward
                ? context.l10n.noNextChapter
                : context.l10n.noPreviousChapter,
            textAlign: TextAlign.center,
          ),
        ReaderStreamEdge.failed => TextButton(
            onPressed: () => unawaited(session.extend(direction)),
            child: Text(context.l10n.retry),
          ),
        ReaderStreamEdge.idle ||
        ReaderStreamEdge.loading =>
          const CircularProgressIndicator(),
      },
    );
  }
}
