import 'package:eyes4u/user/stop_detector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

final _t0 = DateTime(2026, 12, 4, 14, 37);
DateTime _at(int s) => _t0.add(Duration(seconds: s));

/// [n] meters north of a fixed point.
LatLng _north(double n) => LatLng(6.2 + n / 111195, -75.58);

void main() {
  StopDetector walked() {
    final d = StopDetector();
    for (var s = 0; s < 5; s++) {
      d.fix(at: _north(s.toDouble()), speed: 1, time: _at(s));
    }
    return d;
  }

  test('slow for 4 s after walking: stopped', () {
    final d = walked();
    for (var s = 5; s <= 9; s++) {
      d.fix(at: _north(5), speed: 0.1, time: _at(s));
    }
    expect(d.stopped(_at(8)), isFalse);
    expect(d.stopped(_at(9)), isTrue);
  });

  test('one slow fix is not a stop', () {
    final d = walked();
    d.fix(at: _north(5), speed: 0.1, time: _at(5));
    d.fix(at: _north(6), speed: 0.9, time: _at(6));
    expect(d.stopped(_at(12)), isFalse);
  });

  test('walking again ends it', () {
    final d = walked();
    for (var s = 5; s <= 10; s++) {
      d.fix(at: _north(5), speed: 0, time: _at(s));
    }
    expect(d.stopped(_at(10)), isTrue);
    d.fix(at: _north(5.5), speed: 0.6, time: _at(11));
    expect(d.stopped(_at(11)), isFalse);
  });

  test('a phone that always says speed 0 is walking while it moves', () {
    final d = StopDetector();
    for (var s = 0; s <= 20; s++) {
      d.fix(at: _north(s.toDouble()), speed: 0, time: _at(s));
    }
    expect(d.stopped(_at(20)), isFalse);
  });

  test('never before walking', () {
    final d = StopDetector();
    for (var s = 0; s <= 20; s++) {
      d.fix(at: _north(0), speed: 0, time: _at(s));
    }
    expect(d.stopped(_at(20)), isFalse);
  });
}
