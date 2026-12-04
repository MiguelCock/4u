import 'package:latlong2/latlong.dart';

import '../services/geo_utils.dart';

/// Whether the user has stopped walking, from the GPS fixes (0.6.2 field
/// test, 2026-12-04). The server already knew within 2-4 s
/// (`stationary_reason`), but the app said nothing and kept giving turn
/// corrections and progress updates to someone standing still.
///
/// Stopped: GPS speed under [slowSpeed] for [stopAfter], without having
/// moved more than [maxDrift] meters since it slowed (a phone that always
/// reports speed 0 still moves). Walking again: speed [walkSpeed] or more,
/// or moved more than [maxDrift]. Never before the user has walked at all:
/// waiting at the start isn't stopping.
///
/// Pure: fed the fixes, asked with a time.
class StopDetector {
  StopDetector({
    this.slowSpeed = 0.3,
    this.walkSpeed = 0.5,
    this.stopAfter = const Duration(seconds: 4),
    this.maxDrift = 2.5,
  });

  final double slowSpeed;
  final double walkSpeed;
  final Duration stopAfter;
  final double maxDrift;

  DateTime? _slowSince;
  LatLng? _slowAt;
  DateTime? _lastFixAt;
  bool _hasWalked = false;

  /// One GPS fix. The same fix fed twice counts once.
  void fix({
    required LatLng at,
    required double speed,
    required DateTime time,
  }) {
    if (_lastFixAt == time) return;
    _lastFixAt = time;
    final from = _slowAt;
    final moved = from != null && haversineMeters(from, at) > maxDrift;
    if (speed >= walkSpeed || moved) {
      _hasWalked = true;
      _slowSince = null;
      _slowAt = null;
      if (speed < slowSpeed) {
        // Moved, yet slow: a new window starts here.
        _slowSince = time;
        _slowAt = at;
      }
      return;
    }
    if (speed < slowSpeed && _slowSince == null) {
      _slowSince = time;
      _slowAt = at;
    }
  }

  /// Whether the user is standing still at [now].
  bool stopped(DateTime now) {
    final since = _slowSince;
    return _hasWalked && since != null && now.difference(since) >= stopAfter;
  }

  /// When the user slowed to a stop, while [stopped].
  DateTime? get slowSince => _slowSince;

  void reset() {
    _slowSince = null;
    _slowAt = null;
    _lastFixAt = null;
    _hasWalked = false;
  }
}
