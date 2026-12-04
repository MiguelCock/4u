/// Shared tile source for every `flutter_map` usage in the app (map.dart,
/// admin/location_picker_screen.dart) - kept in one place so it's never
/// hand-copied out of sync again. Uses the official OpenStreetMap.org tile
/// server rather than the OpenStreetMap France "hot" mirror - that mirror
/// enforces its own usage policy and started rejecting requests from an
/// actively-used, live-tracking map app with a "does not respect ... base
/// map usage policy" placeholder tile instead of real map tiles.
const String kMapTileUrlTemplate =
    'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const String kMapUserAgentPackageName = 'io.github.miguelcock.eyes4u';

/// Esri World Imagery, the satellite background of the admin maps (no key
/// needed; the credit must be shown, see MapStyleToggle).
const String kSatelliteTileUrlTemplate =
    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
const String kSatelliteAttribution =
    'Esri, Maxar, Earthstar Geographics, GIS User Community';
const String kStreetsAttribution = '© OpenStreetMap contributors';
