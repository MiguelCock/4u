import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The values of the last anchor point an admin created on this phone, so
/// the next one starts from them: points are usually captured in a row
/// along one corridor, with the same building, type, floor and conditions.
/// The description and position are never carried over. Indoor/outdoor is
/// (asked for in the 0.6.2 field test), and the form shows a note to check
/// it: a remembered "indoor" once marked plazas as indoor (Icesi,
/// 2026-11-03).
class CaptureDefaults {
  static const _key = 'capture_defaults_v1';

  final String? placeId;
  final String? buildingId;
  final int? locationTypeId;
  final int? floor;
  final String? lighting;
  final String? surface;
  final bool? indoor;

  const CaptureDefaults({
    this.placeId,
    this.buildingId,
    this.locationTypeId,
    this.floor,
    this.lighting,
    this.surface,
    this.indoor,
  });

  Map<String, dynamic> toJson() => {
    'place_id': placeId,
    'building_id': buildingId,
    'location_type_id': locationTypeId,
    'floor': floor,
    'lighting': lighting,
    'surface': surface,
    'indoor': indoor,
  };

  factory CaptureDefaults.fromJson(Map<String, dynamic> json) =>
      CaptureDefaults(
        placeId: json['place_id'] as String?,
        buildingId: json['building_id'] as String?,
        locationTypeId: json['location_type_id'] as int?,
        floor: json['floor'] as int?,
        lighting: json['lighting'] as String?,
        surface: json['surface'] as String?,
        indoor: json['indoor'] as bool?,
      );

  /// The saved defaults, or empty ones if none were saved or they can't be
  /// read (never throws: the form just starts blank).
  static Future<CaptureDefaults> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return const CaptureDefaults();
      return CaptureDefaults.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const CaptureDefaults();
    }
  }

  Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(toJson()));
    } catch (_) {
      // Remembering is a convenience; a failure must not block creating.
    }
  }
}
