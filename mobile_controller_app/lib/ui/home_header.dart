import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import 'app_theme.dart';
import 'language_button.dart';

/// Intestazione comune alle due modalità del telefono: stato sotto al titolo,
/// lingua a destra e scelta "Controlla / Fatti controllare" sempre visibile.
class HomeHeader extends StatelessWidget {
  final String statusLabel;
  final Color statusColor;
  final bool hostMode;
  final VoidCallback? onSwitchMode;

  const HomeHeader({
    super.key,
    required this.statusLabel,
    required this.statusColor,
    required this.hostMode,
    this.onSwitchMode,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: hostMode ? AppColors.info : AppColors.accent,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  hostMode
                      ? Icons.phone_android_rounded
                      : Icons.desktop_windows_rounded,
                  color: AppColors.onAccent,
                  size: 21,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'InfinityRemote',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        StatusDot(statusColor, size: 7),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            statusLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: AppColors.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const LanguageButton(),
            ],
          ),
          if (onSwitchMode != null) ...[
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.line),
                ),
                child: Row(
                  children: [
                    _segment(tr('Controlla'), !hostMode),
                    _segment(tr('Fatti controllare'), hostMode),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _segment(String label, bool selected) {
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? AppColors.surfaceAlt : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: selected ? null : onSwitchMode,
            child: Container(
              height: 44,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected ? AppColors.text : AppColors.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Raggruppa l'ID a tre cifre (123 456 789) mentre si scrive o si incolla.
class DeviceIdFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    String digitsOf(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');
    final all = digitsOf(newValue.text);
    final digits = all.length > 9 ? all.substring(0, 9) : all;
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && i % 3 == 0) buffer.write(' ');
      buffer.write(digits[i]);
    }
    final text = buffer.toString();
    // Il cursore resta dopo le stesse cifre, anche modificando a metà.
    final end = newValue.selection.end.clamp(0, newValue.text.length);
    final before = digitsOf(
      newValue.text.substring(0, end),
    ).length.clamp(0, digits.length);
    final offset = before == 0 ? 0 : before + (before - 1) ~/ 3;
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}
