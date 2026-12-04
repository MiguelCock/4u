import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import '../services/map_tile_config.dart';

enum MapStyle { satellite, streets }

/// Which background the admin maps show. Satellite by default (0.6.2 field
/// test: placing an anchor point on the real spot is easier on the photo of
/// the campus than on the street map), and the admin's choice is kept on
/// this device.
class AdminMapStyle {
  AdminMapStyle._();

  static const _key = 'admin_map_style';
  static final notifier = ValueNotifier<MapStyle>(MapStyle.satellite);
  static bool _loaded = false;

  /// Reads the saved choice once; never throws.
  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_key) == MapStyle.streets.name) {
        notifier.value = MapStyle.streets;
      }
    } catch (_) {
      // Remembering is a convenience: satellite it is.
    }
  }

  static Future<void> set(MapStyle style) async {
    notifier.value = style;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, style.name);
    } catch (_) {}
  }

  @visibleForTesting
  static void resetForTest() {
    _loaded = false;
    notifier.value = MapStyle.satellite;
  }
}

/// The admin maps' tile layer: satellite or streets, as [AdminMapStyle]
/// says.
class AdminTileLayer extends StatelessWidget {
  const AdminTileLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MapStyle>(
      valueListenable: AdminMapStyle.notifier,
      builder: (context, style, _) => switch (style) {
        MapStyle.satellite => TileLayer(
          key: const ValueKey(MapStyle.satellite),
          urlTemplate: kSatelliteTileUrlTemplate,
          userAgentPackageName: kMapUserAgentPackageName,
          // Imagery stops at 19 on campus; closer, those tiles are enlarged.
          maxNativeZoom: 19,
        ),
        MapStyle.streets => TileLayer(
          key: const ValueKey(MapStyle.streets),
          urlTemplate: kMapTileUrlTemplate,
          userAgentPackageName: kMapUserAgentPackageName,
        ),
      },
    );
  }
}

/// The satellite/streets button, with the shown map's credit under it.
class MapStyleToggle extends StatelessWidget {
  const MapStyleToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ValueListenableBuilder<MapStyle>(
      valueListenable: AdminMapStyle.notifier,
      builder: (context, style, _) {
        final satellite = style == MapStyle.satellite;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton.filledTonal(
              tooltip: satellite ? l10n.mapShowStreets : l10n.mapShowSatellite,
              icon: Icon(satellite ? Icons.map : Icons.satellite_alt),
              onPressed: () => AdminMapStyle.set(
                satellite ? MapStyle.streets : MapStyle.satellite,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              color: Colors.white.withValues(alpha: 0.7),
              child: Text(
                satellite ? kSatelliteAttribution : kStreetsAttribution,
                style: const TextStyle(fontSize: 10, color: Colors.black87),
              ),
            ),
          ],
        );
      },
    );
  }
}
