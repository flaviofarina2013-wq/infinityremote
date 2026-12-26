import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';

/// Stessa palette dell'app telefono: grafite piatto e un solo accento lime.
/// Niente gradienti o neon diffusi, così i dati restano leggibili.
class HostColors {
  static const bg = Color(0xFF0A0A0B);
  static const surface = Color(0xFF131316);
  static const surfaceAlt = Color(0xFF1B1B20);
  static const line = Color(0xFF2A2A31);
  static const text = Color(0xFFF4F2ED);
  static const muted = Color(0xFF9C9CA5);
  static const accent = Color(0xFFC8F751);
  static const onAccent = Color(0xFF0A0A0B);
  static const danger = Color(0xFFFF5F5F);
  static const warn = Color(0xFFFFC15C);
  static const info = Color(0xFF4DD8FF);
  static const ok = Color(0xFF7BE495);
}

class HostType {
  static const mono = TextStyle(
    fontFamily: 'Consolas',
    height: 1.15,
    color: HostColors.text,
  );

  static const micro = TextStyle(
    fontSize: 10,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.6,
    color: HostColors.muted,
  );
}

class HostTheme {
  static ThemeData build() {
    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: HostColors.accent,
      onPrimary: HostColors.onAccent,
      secondary: HostColors.text,
      onSecondary: HostColors.bg,
      error: HostColors.danger,
      onError: Colors.black,
      surface: HostColors.surface,
      onSurface: HostColors.text,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: HostColors.bg,
    );

    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: HostColors.text,
        displayColor: HostColors.text,
      ),
      dividerColor: HostColors.line,
      splashColor: HostColors.accent.withValues(alpha: 0.06),
      highlightColor: HostColors.accent.withValues(alpha: 0.04),
      iconTheme: const IconThemeData(color: HostColors.muted, size: 20),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: HostColors.surfaceAlt,
        isDense: true,
        labelStyle: const TextStyle(color: HostColors.muted, fontSize: 12.5),
        hintStyle: const TextStyle(color: HostColors.muted, fontSize: 12.5),
        prefixIconColor: HostColors.muted,
        suffixIconColor: HostColors.muted,
        border: _border(HostColors.line),
        enabledBorder: _border(HostColors.line),
        focusedBorder: _border(HostColors.accent),
        errorBorder: _border(HostColors.danger),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: HostColors.accent,
        inactiveTrackColor: HostColors.line,
        thumbColor: HostColors.accent,
        overlayColor: HostColors.accent.withValues(alpha: 0.12),
        trackHeight: 3,
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? HostColors.onAccent
                : HostColors.muted,
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? HostColors.accent
                : HostColors.surfaceAlt,
          ),
          side: const WidgetStatePropertyAll(
            BorderSide(color: HostColors.line),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? HostColors.bg
              : HostColors.muted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? HostColors.accent
              : HostColors.surfaceAlt,
        ),
        trackOutlineColor: const WidgetStatePropertyAll(HostColors.line),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: HostColors.accent),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: HostColors.accent,
          foregroundColor: HostColors.onAccent,
          minimumSize: const Size(0, 44),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 12.5,
            letterSpacing: 0.6,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: HostColors.surfaceAlt,
        contentTextStyle: const TextStyle(color: HostColors.text, fontSize: 13),
        behavior: SnackBarBehavior.floating,
        width: 360,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: HostColors.line),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: HostColors.surfaceAlt,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: HostColors.line),
        ),
        textStyle: const TextStyle(fontSize: 12, color: HostColors.text),
      ),
    );
  }

  static OutlineInputBorder _border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: color),
  );
}

class MicroLabel extends StatelessWidget {
  final String text;
  final Color? color;

  const MicroLabel(this.text, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: HostType.micro.copyWith(color: color ?? HostColors.muted),
    );
  }
}

/// Riquadro piatto con bordo: l'unico contenitore usato dalla dashboard.
class HostPanel extends StatelessWidget {
  final String? title;
  final Widget? action;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const HostPanel({
    super.key,
    this.title,
    this.action,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: HostColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: HostColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Row(
              children: [
                Expanded(child: MicroLabel(title!)),
                ?action,
              ],
            ),
            const SizedBox(height: 14),
          ],
          child,
        ],
      ),
    );
  }
}

class StatusPill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData icon;

  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w700,
                fontSize: 11,
                letterSpacing: 0.8,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MetricTile extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 116,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MicroLabel(label),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: HostType.mono.copyWith(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: color ?? HostColors.text,
            ),
          ),
        ],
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

/// Riga etichetta / valore con tasto di copia, usata per gli indirizzi IP.
class CopyRow extends StatelessWidget {
  final String label;
  final String value;
  final String? hint;
  final VoidCallback onCopy;

  const CopyRow({
    super.key,
    required this.label,
    required this.value,
    required this.onCopy,
    this.hint,
  });

  Widget? _hintWidget() {
    final text = hint;
    if (text == null || text.isEmpty) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11.5, color: HostColors.muted),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(width: 92, child: MicroLabel(label)),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HostType.mono.copyWith(fontSize: 13.5),
              ),
              ?_hintWidget(),
            ],
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: tr('Copia'),
          onPressed: onCopy,
          icon: const Icon(Icons.copy_rounded, size: 16),
        ),
      ],
    );
  }
}
