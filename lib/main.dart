// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:graphql_flutter/graphql_flutter.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'src/features/about/presentation/about/controllers/about_controller.dart';
import 'src/global_providers/global_providers.dart';
import 'src/sorayomi.dart';

// Startup diagnostic build: shows each startup step on screen, because the
// target device has no ADB.
final _log = ValueNotifier<List<String>>([]);

void _report(String line) => _log.value = [..._log.value, line];

Future<T> _step<T>(String name, Future<T> Function() run) async {
  _report('$name ...');
  final watch = Stopwatch()..start();
  final slow = Timer(
    const Duration(seconds: 10),
    () => _report('$name still running after 10 s'),
  );
  try {
    final result = await run();
    _report('$name done in ${watch.elapsedMilliseconds} ms');
    return result;
  } catch (error, stack) {
    _report('$name FAILED: $error\n$stack');
    rethrow;
  } finally {
    slow.cancel();
  }
}

class _StartupReport extends StatelessWidget {
  const _StartupReport();

  @override
  Widget build(BuildContext context) => MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: ValueListenableBuilder<List<String>>(
              valueListenable: _log,
              builder: (_, lines, __) => ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  for (final line in lines)
                    Text(line, style: const TextStyle(fontSize: 18)),
                ],
              ),
            ),
          ),
        ),
      );
}

Future<void> main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    FlutterError.onError = (details) => _report(
        'Flutter error: ${details.exceptionAsString()}\n${details.stack}');
    runApp(const _StartupReport());
    _report('First frame requested');
    final packageInfo = await _step('Package info', PackageInfo.fromPlatform);
    final sharedPreferences =
        await _step('Shared preferences', SharedPreferences.getInstance);
    await _step('Hive', initHiveForFlutter);
    _report('Preference keys: ${sharedPreferences.getKeys().toList()..sort()}');
    // Leave the report on screen long enough to photograph.
    await Future<void>.delayed(const Duration(seconds: 8));

    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    GoRouter.optionURLReflectsImperativeAPIs = true;
    _report('Starting app');
    runApp(
      ProviderScope(
        overrides: [
          packageInfoProvider.overrideWithValue(packageInfo),
          sharedPreferencesProvider.overrideWithValue(sharedPreferences),
          hiveStoreProvider.overrideWithValue(HiveStore())
        ],
        child: const Sorayomi(),
      ),
    );
  }, (error, stack) {
    _report('Uncaught: $error\n$stack');
    runApp(const _StartupReport());
  });
}
