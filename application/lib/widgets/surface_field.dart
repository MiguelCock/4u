import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/surface_types.dart';

/// The surface dropdown of the anchor-point forms: not set, or one of
/// [kSurfaceTypes]. An older free-text value is kept as its own option, so
/// editing a point doesn't lose it.
class SurfaceField extends StatelessWidget {
  const SurfaceField({super.key, required this.value, required this.onChanged});

  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final current = value;
    final legacy = current != null && !kSurfaceTypes.contains(current);
    return DropdownButtonFormField<String?>(
      // A new value from outside (remembered defaults) rebuilds the field.
      key: ValueKey(current),
      initialValue: current,
      isExpanded: true,
      decoration: InputDecoration(labelText: l10n.commonSurfaceLabel),
      items: [
        DropdownMenuItem(value: null, child: Text(l10n.commonLightingNotSet)),
        if (legacy) DropdownMenuItem(value: current, child: Text(current)),
        for (final key in kSurfaceTypes)
          DropdownMenuItem(value: key, child: Text(surfaceLabel(l10n, key))),
      ],
      onChanged: onChanged,
    );
  }
}
