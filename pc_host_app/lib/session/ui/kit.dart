import 'dart:io';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';

/// Colori e pezzi comuni alle schermate di sessione, uguali su PC e telefono.
class Ui {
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

  static final TextStyle mono = TextStyle(
    fontFamily: Platform.isWindows ? 'Consolas' : 'monospace',
    fontSize: 12.5,
    height: 1.35,
    color: text,
  );

  static ButtonStyle outlined({Color color = text}) => OutlinedButton.styleFrom(
    foregroundColor: color,
    side: BorderSide(
      color: color == text ? line : color.withValues(alpha: 0.5),
    ),
    minimumSize: const Size(0, 40),
    padding: const EdgeInsets.symmetric(horizontal: 12),
    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  );
}

/// Errore di uno strumento scritto per l'utente.
String errorText(String? code) => switch (code) {
  'refused' => tr('Non permesso dall\'altro dispositivo.'),
  'unsupported' => tr('L\'altro dispositivo non lo supporta.'),
  'notfound' => tr('Non trovato.'),
  'denied' => tr('Windows nega l\'accesso.'),
  'exists' => tr('Esiste già.'),
  'inuse' => tr('File in uso da un altro programma.'),
  'space' => tr('Spazio esaurito.'),
  'name' => tr('Nome non valido.'),
  'changed' => tr('Il file è cambiato durante la copia.'),
  'offline' => tr('Sessione chiusa.'),
  'timeout' => tr('Nessuna risposta.'),
  'connect' => tr('Il servizio non risponde.'),
  'toomany' => tr('Troppi file insieme.'),
  _ => tr('Operazione non riuscita.'),
};

String sizeText(num bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(unit == 0 || value >= 100 ? 0 : 1)} '
      '${units[unit]}';
}

String dateText(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.day)}/${two(t.month)}/${t.year} '
      '${two(t.hour)}:${two(t.minute)}';
}

/// Durata breve: 2 h 05 min, 12 min, 40 s.
String durationText(int seconds) {
  if (seconds < 60) return '$seconds s';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')} min';
}

void toast(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 3)),
    );
}

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  bool danger = true,
}) async =>
    await showDialog<bool>(
      context: context,
      // Dentro il pannello degli strumenti, non sotto il video.
      useRootNavigator: false,
      builder: (context) => AlertDialog(
        backgroundColor: Ui.surface,
        title: Text(title, style: const TextStyle(fontSize: 17)),
        content: Text(text, style: const TextStyle(fontSize: 13.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            style: TextButton.styleFrom(foregroundColor: Ui.muted),
            child: Text(tr('Annulla')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: danger ? Ui.danger : Ui.accent,
            ),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Chiede una riga di testo; null se si annulla o si lascia vuoto.
Future<String?> askText(
  BuildContext context, {
  required String title,
  String initial = '',
}) => showDialog<String>(
  context: context,
  useRootNavigator: false,
  builder: (_) => _TextDialog(title: title, initial: initial),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.title, required this.initial});
  final String title;
  final String initial;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() {
    final value = _text.text.trim();
    Navigator.of(context).pop(value.isEmpty ? null : value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Ui.surface,
    title: Text(widget.title, style: const TextStyle(fontSize: 17)),
    content: SizedBox(
      width: 340,
      child: TextField(
        controller: _text,
        autofocus: true,
        onSubmitted: (_) => _done(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        style: TextButton.styleFrom(foregroundColor: Ui.muted),
        child: Text(tr('Annulla')),
      ),
      TextButton(onPressed: _done, child: Text(tr('OK'))),
    ],
  );
}

PopupMenuItem<T> uiMenuItem<T>(
  T value,
  String label, {
  IconData? icon,
  Color color = Ui.text,
}) => PopupMenuItem(
  value: value,
  height: 42,
  child: Row(
    children: [
      if (icon != null) ...[
        Icon(icon, size: 17, color: color == Ui.text ? Ui.muted : color),
        const SizedBox(width: 12),
      ],
      Flexible(
        child: Text(label, style: TextStyle(fontSize: 13, color: color)),
      ),
    ],
  ),
);

/// Importo con il separatore della lingua scelta.
String moneyText(double value) {
  final text = value.toStringAsFixed(2);
  return L10n.current.value == 'en' ? text : text.replaceFirst('.', ',');
}

/// Numeri affiancati; dove lo spazio è poco, due per riga e larghi uguale.
class UiStats extends StatelessWidget {
  const UiStats(this.stats, {super.key});
  final List<UiStat> stats;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 8.0;
      final wide = box.maxWidth >= 480;
      final odd = stats.length.isOdd;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final (i, s) in stats.indexed)
            wide
                ? s
                : SizedBox(
                    width: odd && i == stats.length - 1
                        ? box.maxWidth
                        : (box.maxWidth - gap) / 2,
                    child: s,
                  ),
        ],
      );
    },
  );
}

/// Un numero con il suo nome sotto.
class UiStat extends StatelessWidget {
  const UiStat({
    super.key,
    required this.value,
    required this.label,
    this.color = Ui.text,
  });
  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 104),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    decoration: BoxDecoration(
      color: Ui.surfaceAlt,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, color: Ui.muted),
        ),
      ],
    ),
  );
}

class UiLabel extends StatelessWidget {
  const UiLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: const TextStyle(
      fontSize: 10.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.4,
      color: Ui.muted,
    ),
  );
}

/// Avviso su una riga: icona e testo.
class UiNote extends StatelessWidget {
  const UiNote(this.text, {super.key, this.icon, this.color = Ui.muted});
  final String text;
  final IconData? icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 1),
        child: Icon(icon ?? Icons.info_outline_rounded, size: 15, color: color),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          text,
          style: TextStyle(fontSize: 12, height: 1.35, color: color),
        ),
      ),
    ],
  );
}

/// Chi controlla deve sapere che la palla è all'altra parte, non fissare una
/// rotella.
class ToolsWaitingNote extends StatelessWidget {
  const ToolsWaitingNote({super.key});

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Ui.warn.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Ui.warn.withValues(alpha: 0.4)),
    ),
    child: UiNote(
      tr(
        'In attesa di conferma: sull\'altro dispositivo qualcuno deve consentire file e strumenti. Con la password di sessione non serve.',
      ),
      icon: Icons.hourglass_top_rounded,
      color: Ui.warn,
    ),
  );
}

class UiTile extends StatelessWidget {
  const UiTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.trailing,
    this.color = Ui.text,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final shown = onTap == null && trailing == null
        ? color.withValues(alpha: 0.45)
        : color;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 19, color: shown),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: shown,
                      ),
                    ),
                    if (subtitle case final text?) ...[
                      const SizedBox(height: 2),
                      Text(
                        text,
                        style: const TextStyle(fontSize: 11.5, color: Ui.muted),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing case final widget?) ...[
                const SizedBox(width: 8),
                widget,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Domanda con due risposte, usata per connessioni e file in arrivo.
class UiQuestion extends StatelessWidget {
  const UiQuestion({
    super.key,
    required this.title,
    required this.text,
    required this.onAnswer,
  });

  final String title;
  final String text;
  final ValueChanged<bool> onAnswer;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Ui.warn.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Ui.warn.withValues(alpha: 0.6)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(text, style: const TextStyle(fontSize: 12.5, height: 1.35)),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => onAnswer(false),
                style: Ui.outlined(color: Ui.danger),
                child: Text(tr('Rifiuta')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: () => onAnswer(true),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                child: Text(tr('Accetta')),
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

/// Impostazione con interruttore e spiegazione.
class UiSwitch extends StatelessWidget {
  const UiSwitch(
    this.title,
    this.subtitle,
    this.value,
    this.onChanged, {
    super.key,
  });
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 11.5, color: Ui.muted),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Switch(value: value, onChanged: onChanged),
      ],
    ),
  );
}
