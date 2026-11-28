import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:tachidesk_sorayomi/src/features/settings/presentation/reader/widgets/reader_padding_slider/reader_padding_slider.dart';
import 'package:tachidesk_sorayomi/src/l10n/generated/app_localizations.dart';

void main() {
  testWidgets('padding previews immediately and saves on release or reset',
      (tester) async {
    final padding = ValueNotifier(0.1);
    addTearDown(padding.dispose);
    final saves = <double>[];
    await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
          body: ValueListenableBuilder<double>(
        valueListenable: padding,
        builder: (_, value, __) => AsyncReaderPaddingSlider(
          readerPadding: padding,
          onChanged: saves.add,
        ),
      )),
    )));
    final control = tester.widget<Slider>(find.byType(Slider));
    control.onChanged!(0.2);
    expect(padding.value, 0.2);
    expect(saves, isEmpty);
    control.onChangeEnd!(0.2);
    expect(saves, [0.2]);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.refresh_rounded));
    expect(padding.value, 0);
    expect(saves, [0.2, 0]);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
