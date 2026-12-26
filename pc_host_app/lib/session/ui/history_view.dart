import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../address_book.dart';
import '../session_history.dart';
import 'book_dialogs.dart';
import 'kit.dart';

/// Chiede una nota per una sessione; vuota la cancella.
Future<void> editSessionNote(
  BuildContext context,
  SessionHistory history,
  SessionRecord record,
) async {
  final text = await showDialog<String>(
    context: context,
    useRootNavigator: false,
    builder: (_) => _NoteDialog(record),
  );
  if (text != null) history.setNote(record, text);
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog(this.record);
  final SessionRecord record;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _text = TextEditingController(text: widget.record.note);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Ui.surface,
    scrollable: true,
    title: Text(
      tr('Nota sulla sessione'),
      style: const TextStyle(fontSize: 17),
    ),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${widget.record.label} · ${dateText(widget.record.start)}',
            style: const TextStyle(fontSize: 12.5, color: Ui.muted),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            autofocus: true,
            minLines: 3,
            maxLines: 8,
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(hintText: tr('Che lavoro hai fatto?')),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        style: TextButton.styleFrom(foregroundColor: Ui.muted),
        child: Text(tr('Annulla')),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(_text.text),
        child: Text(tr('Salva')),
      ),
    ],
  );
}

/// Sessione appena finita: quanto è durata e l'invito a scrivere una nota.
class LastSessionCard extends StatelessWidget {
  const LastSessionCard(this.history, {super.key});
  final SessionHistory history;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: history,
    builder: (context, _) {
      final r = history.lastEnded;
      if (r == null) return const SizedBox();
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
          decoration: BoxDecoration(
            color: Ui.surfaceAlt,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              const Icon(Icons.timer_outlined, size: 19, color: Ui.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  r.note.isNotEmpty
                      ? r.note
                      : tr('Sessione con {name}: {time}', {
                          'name': r.label,
                          'time': durationText(r.seconds),
                        }),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: () =>
                    unawaited(editSessionNote(context, history, r)),
                child: Text(
                  r.note.isEmpty ? tr('Aggiungi nota') : tr('Modifica'),
                ),
              ),
              IconButton(
                tooltip: tr('Chiudi'),
                visualDensity: VisualDensity.compact,
                onPressed: history.dismissLast,
                icon: const Icon(Icons.close_rounded, size: 17),
              ),
            ],
          ),
        ),
      );
    },
  );
}

enum _Period { month, previous, year, all }

/// Registro delle sessioni: tempo per azienda, note e rapporto da consegnare.
class HistoryView extends StatefulWidget {
  const HistoryView({
    super.key,
    required this.history,
    required this.book,
    required this.onExport,
    this.padding = const EdgeInsets.all(20),
  });
  final SessionHistory history;
  final AddressBook book;

  /// Salva il rapporto (CSV) con il nome proposto.
  final Future<void> Function(String text, String fileName) onExport;
  final EdgeInsets padding;

  @override
  State<HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<HistoryView> {
  String? _company;
  _Period _period = _Period.month;

  static String _month(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}';

  (DateTime?, DateTime?, String) _range() {
    final now = DateTime.now();
    return switch (_period) {
      _Period.month => (DateTime(now.year, now.month), null, _month(now)),
      _Period.previous => (
        DateTime(now.year, now.month - 1),
        DateTime(now.year, now.month),
        _month(DateTime(now.year, now.month - 1)),
      ),
      _Period.year => (DateTime(now.year), null, '${now.year}'),
      _Period.all => (null, null, ''),
    };
  }

  double _rate(String company) => widget.book.company(company)?.rate ?? 0;

  Future<void> _export(List<SessionRecord> records, String period) {
    final name = [
      'InfinityRemote',
      if (_company != null && _company!.isNotEmpty)
        _company!.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), ' ').trim(),
      if (period.isNotEmpty) period,
    ].join(' ');
    return widget.onExport(
      SessionHistory.csv(records.reversed, [
        tr('Data'),
        tr('Ora'),
        tr('Azienda'),
        tr('Sede'),
        tr('Dispositivo'),
        'ID',
        tr('Durata'),
        tr('Importo'),
        tr('Nota'),
      ], rate: _rate),
      '$name.csv',
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.history, widget.book]),
    builder: (context, _) {
      final names = <String>{
        for (final c in widget.book.companies) c.name,
        for (final r in widget.history.records)
          if (r.company.isNotEmpty) r.company,
      }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      if (_company != null && _company != '' && !names.contains(_company)) {
        _company = null;
      }
      final (since, until, period) = _range();
      final records = widget.history.select(
        company: _company,
        since: since,
        until: until,
      );
      final totals = SessionHistory.totals(records);
      var amount = 0.0;
      final perCompany = <String, int>{};
      for (final r in records) {
        amount += SessionTotals(1, r.seconds).amount(_rate(r.company));
        perCompany[r.company] = (perCompany[r.company] ?? 0) + r.seconds;
      }
      final ranked = perCompany.entries.where((e) => e.value > 0).toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final rows = <Widget Function()>[
        () => _top(names, totals, amount, records, period),
        if (_company == null && ranked.length > 1)
          () => _shares(ranked.take(6).toList()),
        if (records.isEmpty)
          () => Padding(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: Text(
              tr('Nessuna sessione in questo periodo.'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: Ui.muted),
            ),
          ),
      ];
      String? day;
      for (final r in records) {
        final d = dateText(r.start).split(' ').first;
        if (d != day) {
          day = d;
          rows.add(
            () => Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
              child: Text(
                d,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Ui.muted,
                ),
              ),
            ),
          );
        }
        rows.add(() => _row(r));
      }
      return ListView.builder(
        padding: widget.padding,
        itemCount: rows.length,
        itemBuilder: (_, i) => rows[i](),
      );
    },
  );

  Widget _one(String text) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);

  Widget _top(
    List<String> names,
    SessionTotals totals,
    double amount,
    List<SessionRecord> records,
    String period,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 480;
          final half = (box.maxWidth - 10) / 2;
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: narrow ? half : 230,
                child: DropdownButtonFormField<String?>(
                  initialValue: _company,
                  isExpanded: true,
                  dropdownColor: Ui.surfaceAlt,
                  style: const TextStyle(fontSize: 13.5, color: Ui.text),
                  decoration: InputDecoration(labelText: tr('Azienda')),
                  items: [
                    DropdownMenuItem(value: null, child: _one(tr('Tutte'))),
                    for (final n in names)
                      DropdownMenuItem(value: n, child: _one(n)),
                    DropdownMenuItem(
                      value: '',
                      child: _one(tr('Senza azienda')),
                    ),
                  ],
                  onChanged: (v) => setState(() => _company = v),
                ),
              ),
              SizedBox(
                width: narrow ? half : 200,
                child: DropdownButtonFormField<_Period>(
                  initialValue: _period,
                  isExpanded: true,
                  dropdownColor: Ui.surfaceAlt,
                  style: const TextStyle(fontSize: 13.5, color: Ui.text),
                  decoration: InputDecoration(labelText: tr('Periodo')),
                  items: [
                    DropdownMenuItem(
                      value: _Period.month,
                      child: _one(tr('Questo mese')),
                    ),
                    DropdownMenuItem(
                      value: _Period.previous,
                      child: _one(tr('Mese scorso')),
                    ),
                    DropdownMenuItem(
                      value: _Period.year,
                      child: _one(tr('Quest\'anno')),
                    ),
                    DropdownMenuItem(
                      value: _Period.all,
                      child: _one(tr('Sempre')),
                    ),
                  ],
                  onChanged: (v) => setState(() => _period = v ?? _period),
                ),
              ),
              OutlinedButton.icon(
                onPressed: records.isEmpty
                    ? null
                    : () => unawaited(_export(records, period)),
                style: Ui.outlined(),
                icon: const Icon(Icons.table_view_outlined, size: 17),
                label: Text(tr('Salva il rapporto (Excel)')),
              ),
            ],
          );
        },
      ),
      const SizedBox(height: 14),
      UiStats([
        UiStat(value: '${totals.sessions}', label: tr('Sessioni')),
        UiStat(value: durationText(totals.seconds), label: tr('Tempo totale')),
        if (amount > 0) UiStat(value: moneyText(amount), label: tr('Importo')),
      ]),
    ],
  );

  /// Tempo per azienda, la più impegnativa per prima.
  Widget _shares(List<MapEntry<String, int>> ranked) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 4),
    child: Column(
      children: [
        for (final e in ranked)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Row(
              children: [
                CompanyAvatar(widget.book.company(e.key), size: 26),
                const SizedBox(width: 10),
                SizedBox(
                  width: 112,
                  child: Text(
                    e.key.isEmpty ? tr('Senza azienda') : e.key,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: (e.value / ranked.first.value).clamp(
                        0.02,
                        1.0,
                      ),
                      child: Container(
                        height: 8,
                        decoration: BoxDecoration(
                          color: companyColor(widget.book.company(e.key)),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  durationText(e.value),
                  style: const TextStyle(
                    fontSize: 12,
                    color: Ui.muted,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  Widget _row(SessionRecord r) {
    final open = r == widget.history.current;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Ui.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => unawaited(editSessionNote(context, widget.history, r)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
            child: Row(
              children: [
                CompanyAvatar(widget.book.company(r.company), size: 34),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          dateText(r.start).split(' ').last,
                          if (r.company.isNotEmpty) r.company,
                          if (r.site.isNotEmpty) r.site,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: Ui.muted),
                      ),
                      if (r.note.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          r.note,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, height: 1.35),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  open ? tr('in corso') : durationText(r.seconds),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: open ? Ui.accent : Ui.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: tr('Altro'),
                  color: Ui.surfaceAlt,
                  icon: const Icon(Icons.more_vert_rounded, size: 18),
                  onSelected: (action) {
                    if (action == 'note') {
                      unawaited(editSessionNote(context, widget.history, r));
                    } else {
                      widget.history.remove(r);
                    }
                  },
                  itemBuilder: (_) => [
                    uiMenuItem(
                      'note',
                      r.note.isEmpty ? tr('Aggiungi nota') : tr('Modifica'),
                      icon: Icons.edit_note_rounded,
                    ),
                    if (!open)
                      uiMenuItem(
                        'remove',
                        tr('Elimina dal registro'),
                        icon: Icons.delete_outline_rounded,
                        color: Ui.danger,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
