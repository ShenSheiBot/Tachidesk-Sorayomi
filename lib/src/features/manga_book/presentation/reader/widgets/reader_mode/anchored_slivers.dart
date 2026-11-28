// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/widgets.dart';

/// Key of the sliver that starts at the anchor item; pass it as the
/// `center` of the enclosing [CustomScrollView].
const readerAnchorSliverKey = ValueKey('reader-anchor-sliver');

/// Splits [itemCount] items around the item at [anchor].
///
/// Scroll offset zero is the anchor's leading edge, so items inserted before
/// the anchor extend the scroll range backward without moving what is on
/// screen.
List<Widget> anchoredSlivers({
  required int itemCount,
  required int anchor,
  required IndexedWidgetBuilder itemBuilder,
  required Widget Function(SliverChildDelegate delegate, {Key? key}) sliver,
}) =>
    [
      sliver(SliverChildBuilderDelegate(
        (context, index) => itemBuilder(context, anchor - 1 - index),
        childCount: anchor,
      )),
      sliver(
        SliverChildBuilderDelegate(
          (context, index) => itemBuilder(context, anchor + index),
          childCount: itemCount - anchor,
        ),
        key: readerAnchorSliverKey,
      ),
    ];
