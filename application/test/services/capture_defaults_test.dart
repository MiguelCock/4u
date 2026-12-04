import 'package:eyes4u/services/capture_defaults.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('indoor/outdoor is remembered with the rest (0.6.2)', () async {
    SharedPreferences.setMockInitialValues({});
    await const CaptureDefaults(
      placeId: 'eafit',
      buildingId: 'b38',
      locationTypeId: 10,
      floor: 1,
      lighting: 'bright',
      surface: 'tile',
      indoor: false,
    ).save();
    final loaded = await CaptureDefaults.load();
    expect(loaded.buildingId, 'b38');
    expect(loaded.locationTypeId, 10);
    expect(loaded.floor, 1);
    expect(loaded.surface, 'tile');
    expect(loaded.indoor, isFalse);
  });

  test('defaults saved before 0.6.2 load without indoor', () async {
    SharedPreferences.setMockInitialValues({
      'capture_defaults_v1': '{"place_id":"eafit","surface":"baldosa"}',
    });
    final loaded = await CaptureDefaults.load();
    expect(loaded.placeId, 'eafit');
    expect(loaded.surface, 'baldosa');
    expect(loaded.indoor, isNull);
  });
}
