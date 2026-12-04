import 'package:eyes4u/l10n/app_localizations.dart';
import 'package:eyes4u/services/surface_types.dart';
import 'package:eyes4u/widgets/surface_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(String? value, ValueChanged<String?> onChanged) => MaterialApp(
  locale: const Locale('es'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: SurfaceField(value: value, onChanged: onChanged),
  ),
);

void main() {
  testWidgets('a list of surfaces, picked by tapping', (tester) async {
    String? picked;
    await tester.pumpWidget(_app(null, (v) => picked = v));
    await tester.tap(find.byType(SurfaceField));
    await tester.pumpAndSettle();
    expect(find.text('Adoquín'), findsWidgets);
    await tester.tap(find.text('Césped').last);
    await tester.pumpAndSettle();
    expect(picked, 'grass');
  });

  testWidgets('an older typed value is kept as its own option', (tester) async {
    await tester.pumpWidget(_app('baldosa vieja', (_) {}));
    expect(find.text('baldosa vieja'), findsOneWidget);
  });

  test('every surface has its own label in both languages', () async {
    for (final locale in const [Locale('en'), Locale('es')]) {
      final l10n = await AppLocalizations.delegate.load(locale);
      final labels = {for (final key in kSurfaceTypes) surfaceLabel(l10n, key)};
      expect(labels, hasLength(kSurfaceTypes.length));
      expect(labels.intersection(kSurfaceTypes.toSet()), isEmpty);
    }
  });
}
