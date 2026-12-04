import 'dart:math';

import 'geo_utils.dart';

/// Which way the user faces (degrees from true north), for guidance.
///
/// The compass alone wasn't good enough: in a field test it registered
/// about 70° for every real 90° left turn, so its error grew by ~20° at
/// each corner and guidance kept saying "turn left" on the third straight
/// while the user faced the right way. Here the gyroscope measures how far
/// the user turns, and absolute direction comes from the GPS course while
/// walking a steady straight. The compass only sets the starting direction,
/// and pulls weakly when there's been no walking to anchor to for a while.
///
/// Pure: the screen feeds it sensor readings, the tests feed it numbers.
class HeadingTracker {
  HeadingTracker({
    this.gpsTimeConstant = const Duration(seconds: 3),
    this.compassTimeConstant = const Duration(seconds: 60),
    this.gpsAnchorFor = const Duration(seconds: 60),
    this.minWalkingSpeed = 0.7,
    this.maxCourseSpread = 20,
    this.minCourseAccuracy = 12,
    this.minCourseMoved = 3,
    this.reliableFor = const Duration(seconds: 120),
    this.firstAnchorAgreeDegrees = 45,
    this.firstAnchorConfirmFor = const Duration(seconds: 10),
  });

  /// How fast a steady walking course pulls the heading.
  final Duration gpsTimeConstant;

  /// How fast the compass pulls it, when it pulls at all.
  final Duration compassTimeConstant;

  /// After a GPS anchor, the compass is ignored this long.
  final Duration gpsAnchorFor;

  /// GPS course counts only at this speed (m/s) or faster.
  final double minWalkingSpeed;

  /// ...and only when the last 3 such courses stay within this (degrees).
  final double maxCourseSpread;

  /// ...and only with GPS accuracy this good (meters), having really moved
  /// this far in the last few seconds. Near a building at Icesi, GPS at ±27 m
  /// reported walking at 2.9 m/s with a jumping course while the position
  /// stayed within 15 m. Taking that as walking swung the "trusted" heading
  /// 160° in 10 s with the compass steady, and guidance spun the user round
  /// (2026-11-05). No such tick passes both; on trips that worked most do.
  final double minCourseAccuracy;
  final double minCourseMoved;

  /// With a gyroscope, how long a walking anchor keeps the heading trusted.
  final Duration reliableFor;

  /// The trip's first walking anchor, with a gyroscope, is taken at once
  /// only if the course is within this (degrees) of the current heading or
  /// of the compass. Otherwise the course must stay steady (within
  /// [maxCourseSpread]) for [firstAnchorConfirmFor] before it counts.
  ///
  /// At EAFIT (trip 3f587672, 2026-12-04) the GPS was still settling for
  /// the first 10 s: its fixes moved 6 m south, course 178-197°, while the
  /// user walked west (route 271°, compass ~280°, gyro still). Anchoring on
  /// that turned the heading to ~200° and guidance said "turn right" while
  /// the user walked straight. Before the first anchor the heading isn't
  /// trusted, so waiting only delays turn feedback a few seconds.
  final double firstAnchorAgreeDegrees;
  final Duration firstAnchorConfirmFor;

  double? _heading;
  bool _hasGyro = false;
  List<double>? _gravity;
  DateTime? _lastGyro;
  DateTime? _lastCompassAt;
  DateTime? _lastGps;
  DateTime? _gpsAnchoredAt;
  final List<({double course, DateTime at})> _courses = [];

  /// A course disagreeing with the heading before the first anchor: where
  /// the steady run started, and its direction.
  ({double course, DateTime at})? _disagreeing;

  /// Without a gyroscope: the last compass reading (true north), and how
  /// far it was from the walking direction last time both were known.
  double? _lastCompass;
  double? _compassOffset;

  /// Without a gyroscope the heading counts only this long after the last
  /// steady walking course.
  static const _walkingCourseValidFor = Duration(seconds: 3);

  /// Degrees from true north (0-360), or null before any reading.
  double? get value => _heading == null ? null : _wrap(_heading!);

  /// Whether a gyroscope is feeding this tracker.
  bool get hasGyroscope => _hasGyro;

  /// Whether [value] can be trusted for turn feedback and the photo
  /// heading gate. The raw compass never is: on a phone without a
  /// gyroscope it was ~85 degrees off in a user test, and guidance said
  /// "turn right" for minutes while the user walked straight. With a
  /// gyroscope it is once walking has anchored it; without one, only while
  /// walking a steady straight (the heading is then the GPS course).
  bool reliable(DateTime now) {
    final anchored = _gpsAnchoredAt;
    if (anchored == null) return false;
    return now.difference(anchored) <=
        (_hasGyro ? reliableFor : _walkingCourseValidFor);
  }

  /// `gyro+gps` (anchored to walking recently), `gyro+compass`, `gps`
  /// (no gyroscope, walking), `compass+offset` (no gyroscope, standing,
  /// with an offset learned while walking) or `compass`.
  String get source {
    if (!_hasGyro) {
      final anchored = _gpsAnchoredAt;
      if (anchored != null &&
          (_lastCompassAt ?? anchored).difference(anchored) <=
              _walkingCourseValidFor) {
        return 'gps';
      }
      return _compassOffset == null ? 'compass' : 'compass+offset';
    }
    final anchored = _gpsAnchoredAt;
    return anchored != null &&
            (_lastGyro ?? anchored).difference(anchored) < gpsAnchorFor
        ? 'gyro+gps'
        : 'gyro+compass';
  }

  /// Accelerometer reading (m/s², device axes). At rest it points up, so
  /// its low-passed direction is the vertical the gyro is projected on.
  void accelerometer(double x, double y, double z) {
    final g = _gravity;
    if (g == null) {
      _gravity = [x, y, z];
      return;
    }
    const alpha = 0.1;
    g[0] += alpha * (x - g[0]);
    g[1] += alpha * (y - g[1]);
    g[2] += alpha * (z - g[2]);
  }

  /// Gyroscope reading (rad/s, device axes, counter-clockwise positive).
  /// Its component about the vertical is the turn rate, however the phone
  /// is held; counter-clockwise seen from above lowers the heading.
  void gyro(double x, double y, double z, DateTime at) {
    final last = _lastGyro;
    _lastGyro = at;
    final g = _gravity;
    if (g == null || last == null) return;
    final norm = sqrt(g[0] * g[0] + g[1] * g[1] + g[2] * g[2]);
    if (norm < 1e-3) return;
    _hasGyro = true;
    final heading = _heading;
    if (heading == null) return;
    // A gap (app paused) isn't integrated: the rate is unknown in it.
    final dt = min(at.difference(last).inMicroseconds / 1e6, 0.2);
    if (dt <= 0) return;
    final up = (x * g[0] + y * g[1] + z * g[2]) / norm;
    _heading = heading - up * dt * 180 / pi;
  }

  /// Smoothed compass, already corrected to true north.
  void compass(double trueDegrees, DateTime at) {
    final last = _lastCompassAt;
    _lastCompassAt = at;
    _lastCompass = trueDegrees;
    final heading = _heading;
    if (!_hasGyro) {
      // No gyroscope: while walking the GPS course rules (gpsCourse), and
      // standing still the compass is corrected by the offset it had then.
      final anchored = _gpsAnchoredAt;
      if (anchored != null &&
          at.difference(anchored) <= _walkingCourseValidFor) {
        return;
      }
      _heading = trueDegrees + (_compassOffset ?? 0);
      return;
    }
    if (heading == null) {
      _heading = trueDegrees;
      return;
    }
    final anchored = _gpsAnchoredAt;
    if (anchored != null && at.difference(anchored) < gpsAnchorFor) return;
    if (last == null) return;
    _pull(trueDegrees, at.difference(last), compassTimeConstant);
  }

  /// GPS direction of travel (true north) and speed.
  void gpsCourse(
    double course,
    double speed,
    DateTime at, {
    double? accuracy,
    double? movedMeters,
  }) {
    final last = _lastGps;
    _lastGps = at;
    if (speed < minWalkingSpeed ||
        course.isNaN ||
        (accuracy != null && accuracy > minCourseAccuracy) ||
        (movedMeters != null && movedMeters < minCourseMoved)) {
      _courses.clear();
      _disagreeing = null;
      return;
    }
    if (_hasGyro && _heading != null && _gpsAnchoredAt == null) {
      if (!_firstCourseAgrees(course)) {
        final run = _disagreeing;
        if (run == null ||
            signedTurn(run.course, course).abs() > maxCourseSpread) {
          _disagreeing = (course: course, at: at);
          _courses.clear();
          return;
        }
        if (at.difference(run.at) < firstAnchorConfirmFor) return;
        // Steady long enough: the start direction was wrong, not the GPS.
        _disagreeing = null;
        _gpsAnchoredAt = at;
        _heading = course;
        return;
      }
      _disagreeing = null;
    }
    _courses.add((course: course, at: at));
    _courses.removeWhere(
      (c) => at.difference(c.at) > const Duration(seconds: 5),
    );
    while (_courses.length > 3) {
      _courses.removeAt(0);
    }
    if (_courses.length < 3) return;
    final reference = _courses.last.course;
    final spread = _courses
        .map((c) => signedTurn(reference, c.course).abs())
        .reduce(max);
    if (spread > maxCourseSpread) return;
    _gpsAnchoredAt = at;
    if (!_hasGyro) {
      // Walking direction is the heading; remember how far off the compass
      // was, for when the user stops.
      _heading = course;
      final compass = _lastCompass;
      if (compass != null) _compassOffset = signedTurn(compass, course);
      return;
    }
    if (_heading == null) {
      _heading = course;
      return;
    }
    if (last == null) return;
    final dt = at.difference(last);
    _pull(
      course,
      dt > const Duration(seconds: 2) ? const Duration(seconds: 2) : dt,
      gpsTimeConstant,
    );
  }

  bool _firstCourseAgrees(double course) {
    if (signedTurn(_heading!, course).abs() <= firstAnchorAgreeDegrees) {
      return true;
    }
    final compass = _lastCompass;
    return compass != null &&
        signedTurn(compass, course).abs() <= firstAnchorAgreeDegrees;
  }

  void _pull(double target, Duration dt, Duration timeConstant) {
    final seconds = dt.inMicroseconds / 1e6;
    if (seconds <= 0) return;
    final alpha = 1 - exp(-seconds / (timeConstant.inMicroseconds / 1e6));
    _heading = _heading! + alpha * signedTurn(_heading!, target);
  }

  static double _wrap(double degrees) => (degrees % 360 + 360) % 360;
}
