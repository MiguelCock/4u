import 'package:eyes4u/l10n/app_localizations.dart';
import 'package:eyes4u/services/map_tile_config.dart';
import 'package:eyes4u/widgets/map_tiles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(AdminMapStyle.resetForTest);

  testWidgets('satellite by default; the button switches and is kept', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: MapStyleToggle()),
      ),
    );
    expect(AdminMapStyle.notifier.value, MapStyle.satellite);
    expect(find.text(kSatelliteAttribution), findsOneWidget);
    await tester.tap(find.byTooltip('Show street map'));
    await tester.pump();
    expect(AdminMapStyle.notifier.value, MapStyle.streets);
    expect(find.text(kStreetsAttribution), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('admin_map_style'), 'streets');
  });

  test('a saved choice of streets is read back', () async {
    SharedPreferences.setMockInitialValues({'admin_map_style': 'streets'});
    await AdminMapStyle.load();
    expect(AdminMapStyle.notifier.value, MapStyle.streets);
  });
}
