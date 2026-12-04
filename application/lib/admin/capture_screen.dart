import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../l10n/app_localizations.dart';
import '../services/api_service.dart';
import '../services/location_service.dart';
import 'capture_photo_screen.dart';
import 'location_picker_screen.dart';
import '../services/api_error_messages.dart';
import '../services/capture_checks.dart';
import '../services/capture_defaults.dart';
import '../services/destinations.dart';
import '../services/location_types.dart';
import '../widgets/floor_field.dart';
import '../widgets/guardrail_dialogs.dart';
import '../widgets/location_type_field.dart';
import '../widgets/surface_field.dart';
import '../services/geo_utils.dart';
import '../services/initial_choice.dart';

/// Creates a new `anchor_points` row (position + description only — no
/// photos live here anymore, since one physical point ends up with ~4-8
/// photos). On success, hands off to `CapturePhotoScreen` to take them.
class CaptureScreen extends StatefulWidget {
  /// Pre-selects this university/building if the admin opened this form
  /// while already filtered to one (`AdminHomeScreen`'s
  /// `_anchorPointsBuildingFilterId`, plus that building's own `place_id`)
  /// - falls back to the first fetched place/building otherwise, same as
  /// before.
  final String? initialPlaceId;
  final String? initialBuildingId;

  const CaptureScreen({super.key, this.initialPlaceId, this.initialBuildingId});

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  final _mapApi = MapManagementApi();
  final _locationService = LocationService();
  final _descriptionController = TextEditingController();
  String? _surface;

  List<Map<String, dynamic>> _places = [];
  List<Map<String, dynamic>> _buildingsAll = [];
  List<Map<String, dynamic>> _buildings = [];
  String? _selectedPlaceId;
  String? _selectedBuildingId;
  // Hallway: most points an admin adds while filling in a route are
  // in-between ones, which don't need a description.
  /// Chosen first (C9): the name field appears once there's a type. Null
  /// until chosen, unless the last point's type is remembered.
  int? _selectedLocationTypeId;
  int _floor = 0;
  // The position is never taken silently from the phone: the admin either
  // picks it on the map or taps "Use my location" while standing on the
  // spot. Defaulting to the GPS fix saved points on top of each other.
  LatLng? _pickedPosition;
  Position? _gpsFix;
  Position? _livePosition;
  StreamSubscription<Position>? _positionSubscription;
  // Remembered from the last point (asked for in the 0.6.2 field test), with
  // a note to check it: remembering it once marked plazas as indoor.
  bool? _indoor;
  bool _indoorRemembered = false;
  List<Map<String, dynamic>> _anchors = [];
  String? _lighting;
  bool _loading = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _livePosition = _locationService.lastPosition;
    _positionSubscription = _locationService.positionStream.listen((position) {
      if (mounted) setState(() => _livePosition = position);
    });
    _loadData();
    _loadAnchors();
  }

  /// For the nearby-point warning; best effort, the backend still refuses
  /// an exact duplicate.
  Future<void> _loadAnchors() async {
    try {
      final anchors = await _mapApi.get('/anchor-points');
      if (mounted) {
        setState(
          () => _anchors = (anchors as List).cast<Map<String, dynamic>>(),
        );
      }
    } on ApiException {
      // Without the list there's just no early warning.
    }
  }

  LatLng? get _position => _pickedPosition ?? _gpsFix?.latLng;

  bool get _liveFixIsGoodEnough =>
      _livePosition != null &&
      _livePosition!.accuracy <= kMaxCaptureGpsAccuracyMeters;

  void _useMyLocation() => setState(() {
    _gpsFix = _livePosition;
    _pickedPosition = null;
  });

  Future<void> _loadData() async {
    try {
      final results = await Future.wait([
        _mapApi.get('/places'),
        _mapApi.get('/buildings'),
      ]);
      final defaults = await CaptureDefaults.load();
      if (!mounted) return;
      setState(() {
        _places = (results[0] as List).cast<Map<String, dynamic>>();
        _buildingsAll = (results[1] as List).cast<Map<String, dynamic>>();
        // The admin's current filter wins; otherwise start where the last
        // point was created (ignored if that university is gone).
        if (_places.isNotEmpty) {
          _selectedPlaceId = initialChoice(
            _places,
            widget.initialPlaceId ?? defaults.placeId,
          );
        }
        // The last building, also under a university filter, as long as
        // it belongs to that university (initialChoice ignores it if not).
        _applyBuildingFilter(
          preferredBuildingId: widget.initialBuildingId ?? defaults.buildingId,
        );
        _applyRememberedValues(defaults);
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(
        () => _error = AppLocalizations.of(
          context,
        )!.captureErrorLoadFailed(friendlyApiErrorMessage(context, e)),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Type, floor and capture conditions from the last point created here.
  /// The floor is kept only if it exists in the selected building.
  void _applyRememberedValues(CaptureDefaults defaults) {
    final type = defaults.locationTypeId;
    if (type != null && kLocationTypes.containsKey(type)) {
      _selectedLocationTypeId = type;
    }
    final floor = defaults.floor;
    if (floor != null && floor >= 0 && floor < _selectedBuildingFloors) {
      _floor = floor;
    }
    if (const ['bright', 'moderate', 'dim'].contains(defaults.lighting)) {
      _lighting = defaults.lighting;
    }
    _surface = defaults.surface;
    final indoor = defaults.indoor;
    if (indoor != null) {
      _indoor = indoor;
      _indoorRemembered = true;
    }
  }

  int get _selectedBuildingFloors =>
      _buildings.firstWhere(
            (b) => b['id'] == _selectedBuildingId,
            orElse: () => const {},
          )['floors']
          as int? ??
      1;

  void _applyBuildingFilter({String? preferredBuildingId}) {
    _buildings = _buildingsAll
        .where((b) => b['place_id'] == _selectedPlaceId)
        .toList();
    _selectedBuildingId = initialChoice(_buildings, preferredBuildingId);
  }

  /// Where the picker opens with no GPS, as in the web app: 0,0 is the ocean.
  LatLng? get _selectedBuildingPosition {
    for (final building in _buildings) {
      if (building['id'] != _selectedBuildingId) continue;
      return anchorPosition(building);
    }
    return null;
  }

  Future<void> _pickOnMap() async {
    final fallback = _livePosition;
    final initial =
        _position ??
        (fallback != null
            ? fallback.latLng
            : _selectedBuildingPosition ?? const LatLng(0, 0));
    final result = await Navigator.of(context).push<LatLng>(
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          initialPosition: initial,
          showBuildings: true,
          showAnchorPoints: true,
          buildingsPlaceId: _selectedPlaceId,
          anchorPointsBuildingId: _selectedBuildingId,
          initialFloor: _floor,
        ),
      ),
    );
    if (result != null) {
      setState(() {
        _pickedPosition = result;
        _gpsFix = null;
      });
    }
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context)!;
    final position = _position;
    final description = _descriptionController.text.trim();

    if (_selectedPlaceId == null) {
      setState(() => _error = l10n.commonErrorSelectUniversity);
      return;
    }
    if (_selectedBuildingId == null) {
      setState(() => _error = l10n.captureErrorSelectBuilding);
      return;
    }
    final typeId = _selectedLocationTypeId;
    if (typeId == null) {
      setState(() => _error = l10n.captureErrorSelectType);
      return;
    }
    if (description.isEmpty && descriptionRequiredFor(typeId)) {
      setState(() => _error = l10n.commonErrorDescriptionRequired);
      return;
    }
    if (position == null) {
      setState(() => _error = l10n.captureErrorPositionRequired);
      return;
    }
    if (_indoor == null) {
      setState(() => _error = l10n.captureErrorIndoorRequired);
      return;
    }
    if (isNamedInBetweenPoint(typeId, description) &&
        !await confirmInBetweenName(
          context,
          name: description,
          locationTypeId: typeId,
        )) {
      return;
    }
    final nearby = nearbyPoint(
      _anchors,
      buildingId: _selectedBuildingId,
      floor: _floor,
      position: position,
    );
    if (nearby != null && !await _confirmNearby(nearby)) return;
    if (!mounted) return;

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final surface = _surface;
      final result = await _mapApi.post('/anchor-points', {
        'building_id': _selectedBuildingId,
        'location_type_id': typeId,
        'latitude': position.latitude,
        'longitude': position.longitude,
        // The phone's GPS altitude only means something when the point is
        // where the phone is, not a spot picked on the map.
        'altitude': _gpsFix?.altitude,
        if (nearby != null && nearby.meters < kDuplicatePointMeters)
          'allow_nearby': true,
        'floor': _floor,
        'location_description': description.isEmpty ? null : description,
        'metadata': {
          'indoor': _indoor,
          'lighting': _lighting,
          'surface': surface,
        },
      });
      final id = (result as List).first['id'] as String;
      await CaptureDefaults(
        placeId: _selectedPlaceId,
        buildingId: _selectedBuildingId,
        locationTypeId: typeId,
        floor: _floor,
        lighting: _lighting,
        surface: surface,
        indoor: _indoor,
      ).save();
      // Unnamed in-between points are announced by their type instead.
      final displayName = description.isNotEmpty
          ? description
          : locationTypeLabel(l10n, kLocationTypes[typeId]!);

      if (!mounted) return;
      // The root ScaffoldMessenger keeps this visible over the photo screen
      // pushed right after, so the confirmation isn't lost in the transition.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.green.shade700,
          duration: const Duration(seconds: 5),
          content: Row(
            children: [
              const Icon(Icons.check_circle, color: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l10n.captureSnackbarCreated(displayName),
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CapturePhotoScreen(
            anchorPointId: id,
            anchorPointDescription: displayName,
          ),
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(
        () => _error = AppLocalizations.of(
          context,
        )!.captureErrorSaveFailed(friendlyApiErrorMessage(context, e)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _error = AppLocalizations.of(
          context,
        )!.captureErrorSaveFailed(friendlyApiErrorMessage(context, e)),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<bool> _confirmNearby(
    ({Map<String, dynamic> anchor, double meters}) nearby,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.captureNearbyTitle),
        content: Text(
          l10n.captureNearbyBody(
            anchorDisplayName(l10n, nearby.anchor),
            nearby.meters.toStringAsFixed(1),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.captureNearbySave),
          ),
        ],
      ),
    );
    return save ?? false;
  }

  @override
  void dispose() {
    _positionSubscription?.cancel();
    _descriptionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.captureTitle)),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_places.isEmpty)
                      Text(
                        l10n.commonNoUniversitiesYetHint,
                        style: const TextStyle(color: Colors.red),
                      )
                    else
                      DropdownButtonFormField<String>(
                        initialValue: _selectedPlaceId,
                        decoration: InputDecoration(
                          labelText: l10n.commonUniversityLabel,
                        ),
                        items: _places
                            .map(
                              (p) => DropdownMenuItem(
                                value: p['id'] as String,
                                child: Text(
                                  p['name'] as String? ?? p['id'] as String,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (value) => setState(() {
                          _selectedPlaceId = value;
                          _applyBuildingFilter();
                        }),
                      ),
                    const SizedBox(height: 12),
                    if (_places.isNotEmpty && _buildings.isEmpty)
                      Text(
                        l10n.captureNoBuildingsHint,
                        style: const TextStyle(color: Colors.red),
                      )
                    else if (_buildings.isNotEmpty)
                      DropdownButtonFormField<String>(
                        initialValue: _selectedBuildingId,
                        decoration: InputDecoration(
                          labelText: l10n.commonBuildingLabel,
                        ),
                        items: _buildings
                            .map(
                              (b) => DropdownMenuItem(
                                value: b['id'] as String,
                                child: Text(
                                  b['name'] as String? ?? b['id'] as String,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (value) => setState(() {
                          _selectedBuildingId = value;
                          _floor = 0;
                        }),
                      ),
                    const SizedBox(height: 12),
                    FloorField(
                      value: _floor,
                      buildingFloors: _selectedBuildingFloors,
                      onChanged: (floor) => setState(() => _floor = floor),
                    ),
                    const SizedBox(height: 12),
                    LocationTypeField(
                      value: _selectedLocationTypeId,
                      onChanged: (value) =>
                          setState(() => _selectedLocationTypeId = value),
                    ),
                    const SizedBox(height: 12),
                    // The name only once the type says whether it's needed.
                    if (_selectedLocationTypeId == null)
                      Text(
                        l10n.captureChooseTypeFirst,
                        style: Theme.of(context).textTheme.bodySmall,
                      )
                    else
                      TextField(
                        controller: _descriptionController,
                        decoration: InputDecoration(
                          labelText: l10n.commonDescriptionLabel,
                          helperText:
                              descriptionRequiredFor(_selectedLocationTypeId)
                              ? l10n.commonDescriptionHelper
                              : l10n.commonDescriptionHelperOptional,
                          helperMaxLines: 3,
                        ),
                      ),
                    const SizedBox(height: 12),
                    Text(l10n.captureIndoorQuestion),
                    const SizedBox(height: 4),
                    SegmentedButton<bool>(
                      emptySelectionAllowed: true,
                      segments: [
                        ButtonSegment(
                          value: true,
                          label: Text(l10n.captureIndoor),
                        ),
                        ButtonSegment(
                          value: false,
                          label: Text(l10n.captureOutdoor),
                        ),
                      ],
                      selected: _indoor == null ? <bool>{} : {_indoor!},
                      onSelectionChanged: (selection) => setState(() {
                        _indoor = selection.isEmpty ? null : selection.first;
                        _indoorRemembered = false;
                      }),
                    ),
                    if (_indoorRemembered && _indoor != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          l10n.captureIndoorRemembered,
                          style: TextStyle(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                ? Colors.orange.shade300
                                : Colors.deepOrange.shade800,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      initialValue: _lighting,
                      decoration: InputDecoration(
                        labelText: l10n.commonLightingLabel,
                      ),
                      items: [
                        DropdownMenuItem(
                          value: null,
                          child: Text(l10n.commonLightingNotSet),
                        ),
                        DropdownMenuItem(
                          value: 'bright',
                          child: Text(l10n.commonLightingBright),
                        ),
                        DropdownMenuItem(
                          value: 'moderate',
                          child: Text(l10n.commonLightingModerate),
                        ),
                        DropdownMenuItem(
                          value: 'dim',
                          child: Text(l10n.commonLightingDim),
                        ),
                      ],
                      onChanged: (value) => setState(() => _lighting = value),
                    ),
                    const SizedBox(height: 12),
                    SurfaceField(
                      value: _surface,
                      onChanged: (value) => setState(() => _surface = value),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _pickedPosition != null
                          ? l10n.captureLocationPickedText(
                              _pickedPosition!.latitude.toStringAsFixed(6),
                              _pickedPosition!.longitude.toStringAsFixed(6),
                            )
                          : _gpsFix != null
                          ? l10n.captureLocationGpsFixText(
                              _gpsFix!.latitude.toStringAsFixed(6),
                              _gpsFix!.longitude.toStringAsFixed(6),
                              _gpsFix!.accuracy.toStringAsFixed(0),
                            )
                          : l10n.captureLocationNotSetText,
                      style: _position == null
                          ? TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            )
                          : null,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _pickOnMap,
                      icon: const Icon(Icons.map),
                      label: Text(l10n.commonPickOnMap),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _liveFixIsGoodEnough ? _useMyLocation : null,
                      icon: const Icon(Icons.my_location),
                      label: Text(
                        l10n.captureUseMyLocation(
                          _livePosition?.accuracy.toStringAsFixed(0) ?? '?',
                        ),
                      ),
                    ),
                    if (!_liveFixIsGoodEnough)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          _livePosition == null
                              ? l10n.captureGpsWaiting
                              : l10n.captureGpsTooInaccurate(
                                  _livePosition!.accuracy.toStringAsFixed(0),
                                ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!, style: const TextStyle(color: Colors.red)),
                    ],
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _submitting || _position == null
                          ? null
                          : _submit,
                      child: _submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(l10n.captureSubmitButton),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
