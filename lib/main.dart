// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'src/features/about/presentation/about/controllers/about_controller.dart';
import 'src/global_providers/global_providers.dart';
import 'src/sorayomi.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final packageInfo = await PackageInfo.fromPlatform();
  final sharedPreferences = await SharedPreferences.getInstance();
  unawaited(_deleteLegacyGraphQlCache());

  SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  GoRouter.optionURLReflectsImperativeAPIs = true;
  runApp(
    ProviderScope(
      overrides: [
        packageInfoProvider.overrideWithValue(packageInfo),
        sharedPreferencesProvider.overrideWithValue(sharedPreferences),
      ],
      child: const Sorayomi(),
    ),
  );
}

/// Earlier versions kept the GraphQL cache in a Hive box that nothing read.
/// It only grew, until opening it at startup ran out of memory. Remove it.
Future<void> _deleteLegacyGraphQlCache() async {
  if (kIsWeb) return;
  try {
    final directory = await getApplicationDocumentsDirectory();
    for (final name in ['hive', 'lock', 'hivec']) {
      final file = File('${directory.path}/graphqlclientstore.$name');
      if (await file.exists()) await file.delete();
    }
  } catch (error) {
    debugPrint('Could not delete the legacy GraphQL cache: $error');
  }
}
