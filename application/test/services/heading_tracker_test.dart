import 'dart:math';

import 'package:eyes4u/services/geo_utils.dart';
import 'package:eyes4u/services/heading_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime(2026, 10, 27, 12);
DateTime _at(double seconds) =>
    _t0.add(Duration(microseconds: (seconds * 1e6).round()));

/// Turns [degrees] (positive = right/clockwise) over [seconds] with the
/// phone held upright (y axis up), from [start] seconds.
double _turn(
  HeadingTracker t,
  double degrees, {
  double start = 0,
  double seconds = 2,
  bool upright = true,
}) {
  const step = 0.02;
  final rate = -degrees * pi / 180 / seconds; // CCW positive
  var s = start;
  for (var i = 0; i <= (seconds / step).round(); i++) {
    if (upright) {
      t.accelerometer(0, 9.81, 0);
      t.gyro(0, rate, 0, _at(s));
    } else {
      t.accelerometer(0, 0, 9.81);
      t.gyro(0, 0, rate, _at(s));
    }
    s += step;
  }
  return s;
}

void main() {
  test('a 90 degree turn reads 90 even when the compass says 70', () {
    final t = HeadingTracker();
    t.accelerometer(0, 9.81, 0);
    t.compass(0, _at(0));
    t.gyro(0, 0, 0, _at(0));
    final end = _turn(t, -90, start: 0.02);
    t.compass(290, _at(end)); // the compass only saw 70 degrees
    expect(signedTurn(t.value!, 270).abs(), lessThan(2));
    expect(t.source, 'gyro+compass');
  });

  test('works with the phone flat too', () {
    final t = HeadingTracker();
    t.accelerometer(0, 0, 9.81);
    t.compass(100, _at(0));
    t.gyro(0, 0, 0, _at(0));
    _turn(t, 45, start: 0.02, upright: false);
    expect(t.value, closeTo(145, 1));
  });

  test('walking a steady course corrects a wrong start', () {
    final t = HeadingTracker();
    t.accelerometer(0, 9.81, 0);
    t.compass(115, _at(0)); // 25 degrees off: really facing 90
    for (var s = 0; s <= 10; s++) {
      t.gyro(0, 0, 0, _at(s.toDouble()));
      t.gpsCourse(90, 1.2, _at(s.toDouble()));
    }
    expect(signedTurn(t.value!, 90).abs(), lessThan(2));
    expect(t.source, 'gyro+gps');
    // ...and the disturbed compass no longer pulls it back.
    t.compass(150, _at(11));
    t.compass(150, _at(20));
    expect(signedTurn(t.value!, 90).abs(), lessThan(2));
  });

  test('slow or jumpy GPS courses are ignored', () {
    final t = HeadingTracker();
    t.accelerometer(0, 9.81, 0);
    t.compass(0, _at(0));
    t.gyro(0, 0, 0, _at(0));
    for (var s = 1; s <= 5; s++) {
      t.gpsCourse(90, 0.3, _at(s.toDouble()));
    }
    expect(t.value, closeTo(0, 1e-9));
    for (var s = 6; s <= 10; s++) {
      t.gpsCourse(s.isEven ? 60 : 120, 1.2, _at(s.toDouble()));
    }
    expect(t.value, closeTo(0, 1e-9));
  });

  group('Icesi, 2026-11-05', () {
    HeadingTracker facingNorth() {
      final t = HeadingTracker();
      t.accelerometer(0, 9.81, 0);
      t.compass(0, _at(0));
      t.gyro(0, 0, 0, _at(0));
      t.gyro(0, 0, 0, _at(0.5));
      return t;
    }

    test('bad GPS claiming a walk does not set the direction', () {
      // Trip b73b686d: ±23 m and 2 m/s, a steady-looking course, little real
      // movement. The heading stayed trusted and the user spun round.
      final t = facingNorth();
      for (var s = 1; s <= 10; s++) {
        t.gpsCourse(90, 2.1, _at(s.toDouble()), accuracy: 23, movedMeters: 1.5);
      }
      expect(t.value, closeTo(0, 1e-9));
      expect(t.reliable(_at(10)), isFalse);
    });

    test('good accuracy without moving does not either', () {
      final t = facingNorth();
      for (var s = 1; s <= 10; s++) {
        t.gpsCourse(90, 1.5, _at(s.toDouble()), accuracy: 9, movedMeters: 1);
      }
      expect(t.reliable(_at(10)), isFalse);
    });

    test('real walking still does', () {
      // Trip 72294926: ±9 m, about 5 m walked in 5 s.
      // 90° off the start, so it needs 10 s of steady walking (EAFIT).
      final t = facingNorth();
      for (var s = 1; s <= 12; s++) {
        t.gpsCourse(90, 1.1, _at(s.toDouble()), accuracy: 9, movedMeters: 5);
      }
      expect(t.reliable(_at(12)), isTrue);
      expect(signedTurn(t.value!, 90).abs(), lessThan(40));
    });

    test('a walking anchor stops counting after 2 minutes', () {
      final t = facingNorth();
      for (var s = 1; s <= 4; s++) {
        t.gpsCourse(30, 1.1, _at(s.toDouble()), accuracy: 9, movedMeters: 5);
      }
      expect(t.reliable(_at(120)), isTrue);
      expect(t.reliable(_at(125)), isFalse);
    });
  });

  test('wraps around north', () {
    final t = HeadingTracker();
    t.accelerometer(0, 9.81, 0);
    t.compass(350, _at(0));
    t.gyro(0, 0, 0, _at(0));
    _turn(t, 20, start: 0.02);
    expect(t.value, closeTo(10, 1));
    for (var s = 3; s <= 15; s++) {
      t.gpsCourse(355, 1.0, _at(s.toDouble()));
    }
    expect(signedTurn(t.value!, 355).abs(), lessThan(1));
  });

  test('without a gyroscope it is just the compass', () {
    final t = HeadingTracker();
    t.compass(40, _at(0));
    t.compass(50, _at(1));
    expect(t.value, 50);
    expect(t.source, 'compass');
  });

  group('without a gyroscope', () {
    test('walking: the heading is the GPS course, and reliable', () {
      final t = HeadingTracker();
      t.compass(10, _at(0)); // 80 degrees off
      expect(t.reliable(_at(0)), isFalse);
      for (var s = 1; s <= 4; s++) {
        t.compass(10, _at(s.toDouble()));
        t.gpsCourse(90, 1.1, _at(s.toDouble()));
      }
      expect(t.value, closeTo(90, 1e-9));
      expect(t.reliable(_at(4)), isTrue);
      expect(t.source, 'gps');
    });

    test('standing: compass plus the learned offset, not reliable', () {
      final t = HeadingTracker();
      for (var s = 0; s <= 4; s++) {
        t.compass(10, _at(s.toDouble()));
        t.gpsCourse(90, 1.1, _at(s.toDouble()));
      }
      t.gpsCourse(0, 0.1, _at(5));
      t.compass(20, _at(10));
      expect(t.value, closeTo(100, 1e-9));
      expect(t.reliable(_at(10)), isFalse);
      expect(t.source, 'compass+offset');
    });

    test('never walked: the compass, never reliable', () {
      final t = HeadingTracker();
      t.compass(10, _at(0));
      t.compass(12, _at(1));
      expect(t.value, 12);
      expect(t.reliable(_at(1)), isFalse);
    });
  });

  group('without a compass (B2)', () {
    test('a steady walk sets the heading and the gyroscope keeps it', () {
      final t = HeadingTracker();
      t.accelerometer(0, 9.81, 0);
      t.gyro(0, 0, 0, _at(0));
      t.gyro(0, 0, 0, _at(0.02));
      expect(t.value, isNull); // nothing to start from yet
      for (var s = 1; s <= 4; s++) {
        t.gyro(0, 0, 0, _at(s.toDouble()));
        t.gpsCourse(90, 1.2, _at(s.toDouble()));
      }
      expect(t.value, closeTo(90, 1e-9));
      _turn(t, 90, start: 4.02);
      expect(signedTurn(t.value!, 180).abs(), lessThan(2));
    });

    test('no gyroscope either: only the walking course, never invented', () {
      final t = HeadingTracker();
      expect(t.value, isNull);
      expect(t.reliable(_at(0)), isFalse);
      for (var s = 0; s <= 3; s++) {
        t.gpsCourse(45, 1.1, _at(s.toDouble()));
      }
      expect(t.value, closeTo(45, 1e-9));
      expect(t.source, 'gps');
    });
  });

  test('with a gyroscope, reliable once walking anchored it', () {
    final t = HeadingTracker();
    t.accelerometer(0, 9.81, 0);
    t.compass(10, _at(0));
    t.gyro(0, 0, 0, _at(0));
    t.gyro(0, 0, 0, _at(0.02));
    expect(t.hasGyroscope, isTrue);
    expect(t.reliable(_at(1)), isFalse);
    for (var s = 1; s <= 4; s++) {
      t.gpsCourse(40, 1.1, _at(s.toDouble()));
    }
    expect(t.reliable(_at(60)), isTrue);
  });

  group('EAFIT, 2026-12-04: GPS settling at the start', () {
    HeadingTracker facingWest() {
      final t = HeadingTracker();
      t.accelerometer(0, 9.81, 0);
      t.compass(280, _at(0));
      t.gyro(0, 0, 0, _at(0));
      t.gyro(0, 0, 0, _at(0.02));
      return t;
    }

    test('a course 90° off the gyro and compass is not taken', () {
      // Trip 3f587672's first seconds: walking west, GPS course south.
      final t = facingWest();
      const courses = {2: 197.0, 4: 186.0, 5: 178.0, 7: 177.0, 9: 178.0};
      const more = {10: 189.0, 12: 226.0};
      for (final e in {...courses, ...more}.entries) {
        t.gyro(0, 0, 0, _at(e.key.toDouble()));
        t.compass(285, _at(e.key.toDouble()));
        t.gpsCourse(
          e.value,
          1.0,
          _at(e.key.toDouble()),
          accuracy: 6,
          movedMeters: 5,
        );
      }
      expect(signedTurn(t.value!, 280).abs(), lessThan(10));
      expect(t.reliable(_at(12)), isFalse);
    });

    test('a course agreeing with the compass is taken at once', () {
      final t = facingWest();
      for (var s = 1; s <= 3; s++) {
        t.gpsCourse(265, 1.0, _at(s.toDouble()), accuracy: 6, movedMeters: 5);
      }
      expect(t.reliable(_at(3)), isTrue);
      expect(t.source, 'gyro+gps');
    });

    test('a wrong start is still corrected after 10 s of steady walking', () {
      final t = facingWest(); // the compass was wrong: really walking south
      for (var s = 1; s <= 11; s++) {
        t.gyro(0, 0, 0, _at(s.toDouble()));
        t.gpsCourse(
          180 + (s.isEven ? 5 : -5),
          1.0,
          _at(s.toDouble()),
          accuracy: 6,
          movedMeters: 5,
        );
      }
      expect(t.reliable(_at(11)), isTrue);
      expect(signedTurn(t.value!, 180).abs(), lessThan(10));
    });

    test('after the first anchor, courses count as before', () {
      final t = facingWest();
      for (var s = 1; s <= 3; s++) {
        t.gpsCourse(270, 1.0, _at(s.toDouble()), accuracy: 6, movedMeters: 5);
      }
      for (var s = 4; s <= 10; s++) {
        t.gyro(0, 0, 0, _at(s.toDouble()));
        t.gpsCourse(330, 1.0, _at(s.toDouble()), accuracy: 6, movedMeters: 5);
      }
      expect(signedTurn(t.value!, 330).abs(), lessThan(10));
    });
  });
}
