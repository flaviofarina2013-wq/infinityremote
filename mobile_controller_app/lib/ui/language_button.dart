import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/host_storage_service.dart';
import 'app_theme.dart';

/// Menu della lingua: "Automatica" segue il telefono, le altre voci sono scritte
/// nella propria lingua così si ritrovano sempre.
class LanguageButton extends StatelessWidget {
  const LanguageButton({super.key});

  @override
  Widget build(BuildContext context) {
    final selected = L10n.preference ?? '';
    return PopupMenuButton<String>(
      tooltip: tr('Lingua'),
      icon: const Icon(Icons.language_rounded, size: 20),
      color: AppColors.surfaceAlt,
      initialValue: selected,
      onSelected: (code) {
        L10n.setPreference(code);
        HostStorageService.saveLanguage(L10n.preference);
      },
      itemBuilder: (_) => [
        for (final entry in {
          '': tr('Automatica (sistema)'),
          ...L10n.languages,
        }.entries)
          CheckedPopupMenuItem(
            value: entry.key,
            checked: entry.key == selected,
            child: Text(entry.value, style: const TextStyle(fontSize: 14)),
          ),
      ],
    );
  }
}
