import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/host_ui_prefs.dart';
import 'host_theme.dart';

/// Menu della lingua: "Automatica" segue Windows, le altre voci sono scritte
/// nella propria lingua così si ritrovano sempre.
class LanguageButton extends StatelessWidget {
  const LanguageButton({super.key});

  @override
  Widget build(BuildContext context) {
    final selected = L10n.preference ?? '';
    return PopupMenuButton<String>(
      tooltip: tr('Lingua'),
      icon: const Icon(Icons.language_rounded, size: 18),
      color: HostColors.surfaceAlt,
      initialValue: selected,
      onSelected: (code) {
        L10n.setPreference(code);
        HostUiPrefs.saveLanguage(L10n.preference);
      },
      itemBuilder: (_) => [
        for (final entry in {
          '': tr('Automatica (sistema)'),
          ...L10n.languages,
        }.entries)
          CheckedPopupMenuItem(
            value: entry.key,
            checked: entry.key == selected,
            child: Text(entry.value, style: const TextStyle(fontSize: 13)),
          ),
      ],
    );
  }
}
