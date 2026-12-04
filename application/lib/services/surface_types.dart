import '../l10n/app_localizations.dart';

/// The ground under an anchor point, chosen from a list like the place type
/// (0.6.2 field test: typing it each time was slow and spelled differently).
/// Stored as these keys in `anchor_points.metadata.surface`. Points saved
/// before 0.6.2 may hold free text, which is shown as typed.
const List<String> kSurfaceTypes = [
  'tile',
  'concrete',
  'asphalt',
  'pavers',
  'brick',
  'wood',
  'carpet',
  'grass',
  'gravel',
  'dirt',
  'metal',
  'other',
];

/// The label for a stored surface: translated for a known key, as typed for
/// an older free-text value.
String surfaceLabel(AppLocalizations l10n, String value) => switch (value) {
  'tile' => l10n.surfaceTile,
  'concrete' => l10n.surfaceConcrete,
  'asphalt' => l10n.surfaceAsphalt,
  'pavers' => l10n.surfacePavers,
  'brick' => l10n.surfaceBrick,
  'wood' => l10n.surfaceWood,
  'carpet' => l10n.surfaceCarpet,
  'grass' => l10n.surfaceGrass,
  'gravel' => l10n.surfaceGravel,
  'dirt' => l10n.surfaceDirt,
  'metal' => l10n.surfaceMetal,
  'other' => l10n.surfaceOther,
  _ => value,
};
