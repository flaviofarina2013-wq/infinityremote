import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../address_book.dart';
import '../presence.dart';
import '../session_history.dart';
import 'book_dialogs.dart';
import 'kit.dart';

/// Come aprire un dispositivo.
enum OpenMode { control, view, files }

/// Quello che le schermate delle aziende usano e possono far fare all'app.
class BookContext {
  const BookContext({
    required this.book,
    required this.history,
    required this.presence,
    required this.onOpen,
    this.onNewWindow,
    this.onShortcut,
    this.onContact,
  });

  final AddressBook book;
  final SessionHistory history;
  final PresenceBoard presence;
  final void Function(BookEntry entry, OpenMode mode) onOpen;

  /// Solo dove ha senso (PC): altra finestra e collegamento sul desktop.
  final void Function(BookEntry entry)? onNewWindow;
  final void Function(BookEntry entry)? onShortcut;

  /// 'tel' o 'mailto'; senza, si copia negli appunti.
  final void Function(String kind, String value)? onContact;

  Listenable get listenable => Listenable.merge([book, history, presence]);
}

enum BookScope { all, favorites, online, loose, company }

/// Quali dispositivi si stanno guardando.
class BookFilter {
  const BookFilter(this.scope, [this.company = '']);
  const BookFilter.company(this.company) : scope = BookScope.company;
  static const all = BookFilter(BookScope.all);

  final BookScope scope;
  final String company;

  @override
  bool operator ==(Object other) =>
      other is BookFilter && other.scope == scope && other.company == company;
  @override
  int get hashCode => Object.hash(scope, company);

  String get title => switch (scope) {
    BookScope.all => tr('Tutti i dispositivi'),
    BookScope.favorites => tr('Preferiti'),
    BookScope.online => tr('Accesi adesso'),
    BookScope.loose => tr('Senza azienda'),
    BookScope.company => company,
  };

  IconData get icon => switch (scope) {
    BookScope.all => Icons.grid_view_rounded,
    BookScope.favorites => Icons.star_rounded,
    BookScope.online => Icons.bolt_rounded,
    BookScope.loose => Icons.devices_other_rounded,
    BookScope.company => Icons.business_rounded,
  };

  List<BookEntry> apply(BookContext c, [String query = '', String? tag]) {
    final found = c.book.search(
      query,
      tag: tag,
      favorites: scope == BookScope.favorites,
      company: switch (scope) {
        BookScope.company => company,
        BookScope.loose => '',
        _ => null,
      },
    );
    if (scope != BookScope.online) return found;
    return found
        .where((e) => isOn(c.presence.of(e.id)))
        .toList(growable: false);
  }
}

bool isOn(Presence p) => p == Presence.online || p == Presence.busy;

const Color _online = Color(0xFF7BE495);

(Color, String)? _presenceInfo(Presence p) => switch (p) {
  Presence.unknown => null,
  Presence.offline => (Ui.muted, tr('Spento')),
  Presence.online => (_online, tr('Acceso')),
  Presence.busy => (Ui.warn, tr('In una sessione')),
};

String _devices(int n) =>
    n == 1 ? tr('1 dispositivo') : tr('{n} dispositivi', {'n': n});

String _sites(int n) => n == 1 ? tr('1 sede') : tr('{n} sedi', {'n': n});

Future<void> _wake(BuildContext context, List<BookEntry> entries) async {
  var sent = 0;
  for (final e in entries) {
    try {
      if (await wakeOnLan(e.macs)) sent++;
    } catch (_) {}
  }
  if (!context.mounted) return;
  toast(
    context,
    sent == 0
        ? tr('Segnale non inviato.')
        : tr(
            'Segnale di accensione inviato. Funziona sulla stessa rete, se il PC lo prevede.',
          ),
  );
}

Future<void> _copyBook(
  BuildContext context,
  AddressBook book, [
  String? company,
]) async {
  await Clipboard.setData(ClipboardData(text: book.export(company: company)));
  if (context.mounted) {
    toast(context, tr('Rubrica copiata negli appunti, senza password.'));
  }
}

Future<void> _importBook(BuildContext context, AddressBook book) async {
  final data = await Clipboard.getData(Clipboard.kTextPlain);
  final added = book.import(data?.text ?? '');
  if (!context.mounted) return;
  toast(
    context,
    added == null
        ? tr('Negli appunti non c\'è una rubrica.')
        : tr('Dispositivi aggiunti: {n}', {'n': added}),
  );
}

class _BookMenu extends StatelessWidget {
  const _BookMenu(this.book);
  final AddressBook book;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: tr('Altro'),
    color: Ui.surfaceAlt,
    icon: const Icon(Icons.more_vert_rounded, size: 18),
    onSelected: (action) => unawaited(
      action == 'export'
          ? _copyBook(context, book)
          : _importBook(context, book),
    ),
    itemBuilder: (_) => [
      uiMenuItem(
        'export',
        tr('Copia la rubrica'),
        icon: Icons.copy_all_rounded,
      ),
      uiMenuItem(
        'import',
        tr('Importa dagli appunti'),
        icon: Icons.content_paste_go_rounded,
      ),
    ],
  );
}

/// Vista a due colonne per finestre larghe: elenco delle aziende a sinistra,
/// azienda scelta a destra. I dispositivi si spostano trascinandoli.
class CompaniesPane extends StatefulWidget {
  const CompaniesPane(this.data, {super.key});
  final BookContext data;

  @override
  State<CompaniesPane> createState() => _CompaniesPaneState();
}

class _CompaniesPaneState extends State<CompaniesPane> {
  BookFilter _filter = BookFilter.all;

  void _select(BookFilter f) => setState(() => _filter = f);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.data.listenable,
    builder: (context, _) {
      final book = widget.data.book;
      if (_filter.scope == BookScope.company &&
          book.company(_filter.company) == null) {
        _filter = BookFilter.all;
      }
      return Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Ui.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Ui.line),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 264,
              decoration: const BoxDecoration(
                border: Border(right: BorderSide(color: Ui.line)),
              ),
              child: _Sidebar(widget.data, _filter, _select),
            ),
            Expanded(
              child: CompanyDetail(
                widget.data,
                key: ValueKey((_filter.scope, _filter.company)),
                filter: _filter,
                onFilter: _select,
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _Sidebar extends StatelessWidget {
  const _Sidebar(this.data, this.filter, this.onSelect);
  final BookContext data;
  final BookFilter filter;
  final ValueChanged<BookFilter> onSelect;

  @override
  Widget build(BuildContext context) {
    final book = data.book;
    final loose = book.count('');
    Widget scope(BookScope s, int count) {
      final f = BookFilter(s);
      return _SideRow(
        leading: Icon(
          f.icon,
          size: 18,
          color: f == filter ? Ui.accent : Ui.muted,
        ),
        title: f.title,
        count: count,
        selected: f == filter,
        onTap: () => onSelect(f),
        onDrop: s == BookScope.loose ? (e) => book.move(e, '') : null,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
            children: [
              scope(BookScope.all, book.entries.length),
              if (book.entries.any((e) => e.favorite))
                scope(
                  BookScope.favorites,
                  book.entries.where((e) => e.favorite).length,
                ),
              if (data.presence.supported)
                scope(
                  BookScope.online,
                  data.presence.online(book.entries.map((e) => e.id)),
                ),
              if (loose > 0 && book.companies.isNotEmpty)
                scope(BookScope.loose, loose),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 0, 4),
                child: Row(
                  children: [
                    Expanded(child: UiLabel(tr('Aziende'))),
                    _BookMenu(book),
                  ],
                ),
              ),
              if (book.companies.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                  child: Text(
                    tr('Crea un\'azienda, poi trascina qui i dispositivi.'),
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: Ui.muted,
                    ),
                  ),
                ),
              for (final c in book.companies)
                _SideRow(
                  leading: CompanyAvatar(c, size: 28),
                  title: c.name,
                  subtitle: c.sites.isEmpty ? null : _sites(c.sites.length),
                  count: book.count(c.name),
                  online: data.presence.online([
                    for (final e in book.entries)
                      if (e.company == c.name) e.id,
                  ]),
                  selected: filter == BookFilter.company(c.name),
                  onTap: () => onSelect(BookFilter.company(c.name)),
                  onDrop: (e) => book.move(e, c.name),
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: Ui.line),
        Padding(
          padding: const EdgeInsets.all(12),
          child: OutlinedButton.icon(
            onPressed: () async {
              final name = await editCompany(context, book);
              if (name != null) onSelect(BookFilter.company(name));
            },
            style: Ui.outlined(),
            icon: const Icon(Icons.add_business_rounded, size: 17),
            label: Text(tr('Nuova azienda')),
          ),
        ),
      ],
    );
  }
}

class _SideRow extends StatelessWidget {
  const _SideRow({
    required this.leading,
    required this.title,
    required this.count,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.online = 0,
    this.onDrop,
  });
  final Widget leading;
  final String title;
  final String? subtitle;
  final int count;
  final int online;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<BookEntry>? onDrop;

  @override
  Widget build(BuildContext context) {
    Widget row(bool over) => Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: over
            ? Ui.accent.withValues(alpha: 0.16)
            : selected
            ? Ui.surfaceAlt
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: over ? const BorderSide(color: Ui.accent) : BorderSide.none,
        ),
        child: InkWell(
          customBorder: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                SizedBox(width: 28, child: Center(child: leading)),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      if (subtitle case final text?)
                        Text(
                          text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: Ui.muted),
                        ),
                    ],
                  ),
                ),
                if (online > 0) ...[
                  _Dot(_online),
                  const SizedBox(width: 5),
                  Text(
                    '$online',
                    style: const TextStyle(fontSize: 11.5, color: _online),
                  ),
                  const SizedBox(width: 10),
                ],
                Text(
                  '$count',
                  style: const TextStyle(fontSize: 11.5, color: Ui.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final drop = onDrop;
    if (drop == null) return row(false);
    return DragTarget<BookEntry>(
      onAcceptWithDetails: (d) => drop(d.data),
      builder: (_, over, _) => row(over.isNotEmpty),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.color, {this.size = 7});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// Schermata di una sola azienda, per il telefono e le finestre strette.
class CompanyScreen extends StatefulWidget {
  const CompanyScreen(this.data, this.filter, {super.key});
  final BookContext data;
  final BookFilter filter;

  @override
  State<CompanyScreen> createState() => _CompanyScreenState();
}

class _CompanyScreenState extends State<CompanyScreen> {
  late BookFilter _filter = widget.filter;
  bool _left = false;

  void _leave() {
    if (_left || !mounted) return;
    _left = true;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    return ListenableBuilder(
      listenable: data.listenable,
      builder: (context, _) {
        if (_filter.scope == BookScope.company &&
            data.book.company(_filter.company) == null) {
          // Azienda eliminata: non c'è più niente da mostrare.
          WidgetsBinding.instance.addPostFrameCallback((_) => _leave());
          return const Scaffold(backgroundColor: Ui.bg);
        }
        return Scaffold(
          backgroundColor: Ui.bg,
          appBar: AppBar(
            backgroundColor: Ui.bg,
            surfaceTintColor: Colors.transparent,
            title: Text(
              _filter.scope == BookScope.company
                  ? tr('Azienda')
                  : _filter.title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
          body: SafeArea(
            top: false,
            child: CompanyDetail(
              BookContext(
                book: data.book,
                history: data.history,
                presence: data.presence,
                onNewWindow: data.onNewWindow,
                onShortcut: data.onShortcut,
                onContact: data.onContact,
                onOpen: (entry, mode) {
                  _leave();
                  data.onOpen(entry, mode);
                },
              ),
              key: ValueKey((_filter.scope, _filter.company)),
              filter: _filter,
              onFilter: (f) => setState(() => _filter = f),
              narrow: true,
            ),
          ),
        );
      },
    );
  }
}

/// Intestazione, numeri, ricerca e dispositivi divisi per sede.
class CompanyDetail extends StatefulWidget {
  const CompanyDetail(
    this.data, {
    super.key,
    required this.filter,
    required this.onFilter,
    this.narrow = false,
  });
  final BookContext data;
  final BookFilter filter;
  final ValueChanged<BookFilter> onFilter;
  final bool narrow;

  @override
  State<CompanyDetail> createState() => _CompanyDetailState();
}

class _CompanyDetailState extends State<CompanyDetail> {
  final TextEditingController _query = TextEditingController();
  String? _tag;
  static bool? _list;
  final Set<String> _closed = {};

  BookContext get _data => widget.data;
  AddressBook get _book => _data.book;
  bool get _asList => _list ?? widget.narrow;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Company? get _company => widget.filter.scope == BookScope.company
      ? _book.company(widget.filter.company)
      : null;

  Future<void> _add([String site = '']) =>
      editEntry(context, _book, company: _company?.name ?? '', site: site);

  Future<void> _editCompany(Company c) async {
    final name = await editCompany(context, _book, company: c);
    if (name != null && mounted) widget.onFilter(BookFilter.company(name));
  }

  Future<void> _removeCompany(Company c) async {
    final ok = await confirmAction(
      context,
      title: tr('Elimina {name}', {'name': c.name}),
      text: tr(
        'I dispositivi restano nella rubrica, senza azienda. Il registro delle sessioni non cambia.',
      ),
      action: tr('Elimina'),
    );
    if (ok) _book.removeCompany(c.name);
  }

  Future<void> _removeSite(Company c, CompanySite s) async {
    final ok = await confirmAction(
      context,
      title: tr('Elimina {name}', {'name': s.name}),
      text: tr('I dispositivi restano in {name}, senza sede.', {
        'name': c.name,
      }),
      action: tr('Elimina'),
    );
    if (ok) _book.removeSite(c.name, s.name);
  }

  void _contact(String kind, String value) {
    final open = _data.onContact;
    if (open != null) {
      open(kind, value);
      return;
    }
    unawaited(Clipboard.setData(ClipboardData(text: value)));
    toast(context, tr('Copiato: {text}', {'text': value}));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final all = widget.filter.apply(_data);
      final tags = <String>{for (final e in all) ...e.tags};
      if (_tag != null && !tags.contains(_tag)) _tag = null;
      final found = widget.filter.apply(_data, _query.text, _tag);
      final searching = _query.text.trim().isNotEmpty || _tag != null;
      final side = widget.narrow ? 18.0 : 22.0;
      final width = box.maxWidth - side * 2;
      final columns = _asList ? 1 : (width / 290).floor().clamp(1, 4);
      final rows = <Widget Function()>[
        () => _header(all),
        if (all.length > 4 || tags.isNotEmpty) () => _filters(tags, all.length),
        ..._sections(found, columns, searching),
      ];
      return ListView.builder(
        padding: EdgeInsets.fromLTRB(side, widget.narrow ? 4 : 20, side, 24),
        itemCount: rows.length,
        itemBuilder: (_, i) => rows[i](),
      );
    },
  );

  Widget _header(List<BookEntry> all) {
    final c = _company;
    final month = _data.history.month(switch (widget.filter.scope) {
      BookScope.company => widget.filter.company,
      BookScope.loose => '',
      _ => null,
    });
    final online = _data.presence.online(all.map((e) => e.id));
    final wakeable = [
      for (final e in all)
        if (e.macs.isNotEmpty && !isOn(_data.presence.of(e.id))) e,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (c != null)
              CompanyAvatar(c, size: 56)
            else
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: Ui.surfaceAlt,
                  borderRadius: BorderRadius.circular(17),
                ),
                child: Icon(widget.filter.icon, size: 25, color: Ui.accent),
              ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.filter.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 21,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (c != null && c.contact.isNotEmpty) c.contact,
                      if (c != null && c.sites.isNotEmpty)
                        _sites(c.sites.length),
                      _devices(all.length),
                    ].join(' · '),
                    style: const TextStyle(fontSize: 12.5, color: Ui.muted),
                  ),
                  if (c != null && (c.phone.isNotEmpty || c.email.isNotEmpty))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 16,
                        children: [
                          if (c.phone.isNotEmpty)
                            _ContactLink(
                              icon: Icons.call_outlined,
                              text: c.phone,
                              onTap: () => _contact('tel', c.phone),
                            ),
                          if (c.email.isNotEmpty)
                            _ContactLink(
                              icon: Icons.mail_outline_rounded,
                              text: c.email,
                              onTap: () => _contact('mailto', c.email),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (c != null)
              PopupMenuButton<String>(
                tooltip: tr('Altro'),
                color: Ui.surfaceAlt,
                icon: const Icon(Icons.more_horiz_rounded, size: 20),
                onSelected: (action) => unawaited(switch (action) {
                  'edit' => _editCompany(c),
                  'copy' => _copyBook(context, _book, c.name),
                  'wake' => _wake(context, wakeable),
                  _ => _removeCompany(c),
                }),
                itemBuilder: (_) => [
                  uiMenuItem(
                    'edit',
                    tr('Modifica azienda'),
                    icon: Icons.edit_outlined,
                  ),
                  if (wakeable.isNotEmpty)
                    uiMenuItem(
                      'wake',
                      tr('Accendi tutti i PC'),
                      icon: Icons.power_settings_new_rounded,
                    ),
                  uiMenuItem(
                    'copy',
                    tr('Copia solo questa azienda'),
                    icon: Icons.copy_all_rounded,
                  ),
                  uiMenuItem(
                    'remove',
                    tr('Elimina azienda'),
                    icon: Icons.delete_outline_rounded,
                    color: Ui.danger,
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => unawaited(_add()),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(tr('Aggiungi dispositivo')),
            ),
            if (c != null)
              OutlinedButton.icon(
                onPressed: () => unawaited(editSite(context, _book, c.name)),
                style: Ui.outlined(),
                icon: const Icon(Icons.add_location_alt_outlined, size: 17),
                label: Text(tr('Nuova sede')),
              ),
          ],
        ),
        if (all.isNotEmpty) ...[
          const SizedBox(height: 14),
          UiStats([
            if (_data.presence.supported)
              UiStat(
                value: '$online/${all.length}',
                label: tr('Accesi adesso'),
                color: online > 0 ? _online : Ui.text,
              ),
            UiStat(
              value: '${month.sessions}',
              label: tr('Sessioni questo mese'),
            ),
            UiStat(
              value: durationText(month.seconds),
              label: tr('Tempo questo mese'),
            ),
            if (c != null && c.rate > 0 && month.seconds > 0)
              UiStat(
                value: moneyText(month.amount(c.rate)),
                label: tr('Importo questo mese'),
              ),
          ]),
        ],
        if (c != null && c.notes.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Ui.surfaceAlt,
              borderRadius: BorderRadius.circular(14),
            ),
            child: UiNote(
              c.notes,
              icon: Icons.sticky_note_2_outlined,
              color: Ui.text,
            ),
          ),
        ],
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _filters(Set<String> tags, int count) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (count > 4)
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _query,
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    hintText: tr('Cerca nome, sede, etichetta o ID'),
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _query.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: tr('Cancella'),
                            onPressed: () => setState(_query.clear),
                            icon: const Icon(Icons.close_rounded, size: 17),
                          ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: _asList
                    ? tr('Mostra a schede')
                    : tr('Mostra a elenco'),
                onPressed: () => setState(() => _list = !_asList),
                icon: Icon(
                  _asList
                      ? Icons.grid_view_rounded
                      : Icons.view_agenda_outlined,
                  size: 19,
                ),
              ),
            ],
          ),
        if (tags.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in _book.tags.where(tags.contains).take(16))
                _TagChip(
                  t,
                  selected: t == _tag,
                  onTap: () => setState(() => _tag = t == _tag ? null : t),
                ),
            ],
          ),
        ],
      ],
    ),
  );

  Iterable<Widget Function()> _sections(
    List<BookEntry> found,
    int columns,
    bool searching,
  ) sync* {
    if (_book.entries.isEmpty && _book.companies.isEmpty) {
      yield () => _Welcome(_book);
      return;
    }
    if (found.isEmpty && (searching || (_company?.sites.isEmpty ?? true))) {
      yield () => _Nothing(
        searching
            ? tr('Nessun dispositivo corrisponde alla ricerca.')
            : tr('Qui non c\'è ancora nessun dispositivo.'),
      );
      return;
    }
    final c = _company;
    if (c != null && c.sites.isNotEmpty) {
      for (final s in c.sites) {
        final group = [
          for (final e in found)
            if (e.site == s.name) e,
        ];
        if (group.isEmpty && searching) continue;
        yield* _group(
          s.name,
          group,
          columns,
          () => _GroupHeader(
            leading: const Icon(
              Icons.place_outlined,
              size: 18,
              color: Ui.muted,
            ),
            title: s.name,
            subtitle: s.address,
            count: group.length,
            closed: _closed.contains(s.name),
            onTap: () => _toggle(s.name),
            onDrop: (e) => _book.move(e, c.name, s.name),
            trailing: PopupMenuButton<String>(
              tooltip: tr('Altro'),
              color: Ui.surfaceAlt,
              icon: const Icon(Icons.more_horiz_rounded, size: 18),
              onSelected: (action) => unawaited(switch (action) {
                'add' => _add(s.name),
                'edit' => editSite(context, _book, c.name, site: s),
                _ => _removeSite(c, s),
              }),
              itemBuilder: (_) => [
                uiMenuItem(
                  'add',
                  tr('Aggiungi dispositivo'),
                  icon: Icons.add_rounded,
                ),
                uiMenuItem(
                  'edit',
                  tr('Modifica sede'),
                  icon: Icons.edit_outlined,
                ),
                uiMenuItem(
                  'remove',
                  tr('Elimina sede'),
                  icon: Icons.delete_outline_rounded,
                  color: Ui.danger,
                ),
              ],
            ),
          ),
        );
      }
      final loose = [
        for (final e in found)
          if (c.site(e.site) == null) e,
      ];
      if (loose.isNotEmpty) {
        yield* _group(
          '',
          loose,
          columns,
          () => _GroupHeader(
            leading: const Icon(
              Icons.devices_other_rounded,
              size: 18,
              color: Ui.muted,
            ),
            title: tr('Senza sede'),
            count: loose.length,
            closed: _closed.contains(''),
            onTap: () => _toggle(''),
            onDrop: (e) => _book.move(e, c.name),
          ),
        );
      }
      return;
    }
    if (widget.filter.scope == BookScope.all && _book.companies.isNotEmpty) {
      for (final company in <Company?>[..._book.companies, null]) {
        final name = company?.name ?? '';
        final group = [
          for (final e in found)
            if (e.company == name) e,
        ];
        if (group.isEmpty) continue;
        yield* _group(
          name,
          group,
          columns,
          () => _GroupHeader(
            leading: CompanyAvatar(company, size: 26),
            title: company?.name ?? tr('Senza azienda'),
            count: group.length,
            closed: _closed.contains(name),
            onTap: () => _toggle(name),
            onDrop: (e) => _book.move(e, name),
            trailing: company == null
                ? null
                : IconButton(
                    tooltip: tr('Apri azienda'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => widget.onFilter(BookFilter.company(name)),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 17),
                  ),
          ),
        );
      }
      return;
    }
    yield* _cards(found, columns);
  }

  void _toggle(String key) => setState(
    () => _closed.contains(key) ? _closed.remove(key) : _closed.add(key),
  );

  Iterable<Widget Function()> _group(
    String key,
    List<BookEntry> entries,
    int columns,
    Widget Function() header,
  ) sync* {
    yield header;
    if (_closed.contains(key)) return;
    if (entries.isEmpty) {
      yield () => Padding(
        padding: const EdgeInsets.fromLTRB(28, 0, 0, 10),
        child: Text(
          tr('Nessun dispositivo in questa sede.'),
          style: const TextStyle(fontSize: 12, color: Ui.muted),
        ),
      );
      return;
    }
    yield* _cards(entries, columns);
  }

  Iterable<Widget Function()> _cards(
    List<BookEntry> entries,
    int columns,
  ) sync* {
    if (_asList) {
      for (final e in entries) {
        yield () => DeviceRow(_data, e, drag: !widget.narrow);
      }
      return;
    }
    for (var i = 0; i < entries.length; i += columns) {
      final row = entries.skip(i).take(columns).toList();
      yield () => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = 0; j < columns; j++) ...[
                if (j > 0) const SizedBox(width: 10),
                Expanded(
                  child: j < row.length
                      ? _DeviceCard(_data, row[j], drag: !widget.narrow)
                      : const SizedBox(),
                ),
              ],
            ],
          ),
        ),
      );
    }
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip(this.text, {this.selected = false, this.onTap});
  final String text;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? Ui.accent : Ui.surfaceAlt,
    shape: StadiumBorder(
      side: BorderSide(color: selected ? Ui.accent : Ui.line),
    ),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: Padding(
        padding: onTap == null
            ? const EdgeInsets.symmetric(horizontal: 8, vertical: 2)
            : const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: onTap == null ? 10.5 : 11.5,
            fontWeight: FontWeight.w600,
            color: selected ? Ui.onAccent : Ui.muted,
          ),
        ),
      ),
    ),
  );
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.leading,
    required this.title,
    required this.count,
    required this.closed,
    required this.onTap,
    this.subtitle = '',
    this.onDrop,
    this.trailing,
  });
  final Widget leading;
  final String title;
  final String subtitle;
  final int count;
  final bool closed;
  final VoidCallback onTap;
  final ValueChanged<BookEntry>? onDrop;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    Widget row(bool over) => Container(
      margin: const EdgeInsets.only(top: 4, bottom: 6),
      decoration: BoxDecoration(
        color: over ? Ui.accent.withValues(alpha: 0.14) : null,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    leading,
                    const SizedBox(width: 10),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (subtitle.isNotEmpty)
                            Text(
                              subtitle.replaceAll('\n', ', '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Ui.muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '$count',
                      style: const TextStyle(fontSize: 12, color: Ui.muted),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      closed
                          ? Icons.chevron_right_rounded
                          : Icons.expand_more_rounded,
                      size: 18,
                      color: Ui.muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
    final drop = onDrop;
    if (drop == null) return row(false);
    return DragTarget<BookEntry>(
      onAcceptWithDetails: (d) => drop(d.data),
      builder: (_, over, _) => row(over.isNotEmpty),
    );
  }
}

/// Icona del dispositivo con il pallino di stato.
class _DeviceIcon extends StatelessWidget {
  const _DeviceIcon(this.entry, this.presence);
  final BookEntry entry;
  final Presence presence;

  @override
  Widget build(BuildContext context) {
    final info = _presenceInfo(presence);
    return SizedBox(
      width: 42,
      height: 42,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Ui.bg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              entry.os == 'Android'
                  ? Icons.smartphone_rounded
                  : Icons.computer_rounded,
              size: 19,
              color: isOn(presence) ? Ui.accent : Ui.muted,
            ),
          ),
          if (info != null)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: const BoxDecoration(
                  color: Ui.surfaceAlt,
                  shape: BoxShape.circle,
                ),
                child: _Dot(info.$1, size: 9),
              ),
            ),
        ],
      ),
    );
  }
}

String _detail(BookEntry e, Presence p) {
  final info = _presenceInfo(p);
  final last = e.lastConnected;
  return [
    if (e.name.isNotEmpty) BookEntry.formatId(e.id),
    if (info != null) info.$2 else if (last != null) dateText(last),
  ].join(' · ');
}

class _DeviceMenu extends StatelessWidget {
  const _DeviceMenu(this.data, this.entry, {this.full = false});
  final BookContext data;
  final BookEntry entry;

  /// Anche "solo guardare" e "file", quando non ci sono i pulsanti.
  final bool full;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    return PopupMenuButton<String>(
      tooltip: tr('Altro'),
      color: Ui.surfaceAlt,
      icon: const Icon(Icons.more_vert_rounded, size: 18),
      onSelected: (action) async {
        switch (action) {
          case 'view':
            data.onOpen(e, OpenMode.view);
          case 'files':
            data.onOpen(e, OpenMode.files);
          case 'window':
            data.onNewWindow?.call(e);
          case 'shortcut':
            data.onShortcut?.call(e);
          case 'wake':
            await _wake(context, [e]);
          case 'move':
            await moveEntry(context, data.book, e);
          case 'copy':
            await Clipboard.setData(
              ClipboardData(text: BookEntry.formatId(e.id)),
            );
            if (context.mounted) {
              toast(
                context,
                tr('Copiato: {text}', {'text': BookEntry.formatId(e.id)}),
              );
            }
          case 'edit':
            await editEntry(context, data.book, entry: e);
          case 'remove':
            final ok = await confirmAction(
              context,
              title: tr('Rimuovi dalla rubrica'),
              text: '${e.label}\n${BookEntry.formatId(e.id)}',
              action: tr('Rimuovi'),
            );
            if (ok) data.book.remove(e.id);
        }
      },
      itemBuilder: (_) => [
        if (full) ...[
          uiMenuItem(
            'view',
            tr('Solo guardare'),
            icon: Icons.visibility_outlined,
          ),
          uiMenuItem(
            'files',
            tr('Trasferisci file'),
            icon: Icons.folder_copy_outlined,
          ),
        ],
        if (data.onNewWindow != null)
          uiMenuItem(
            'window',
            tr('Apri in un\'altra finestra'),
            icon: Icons.open_in_new_rounded,
          ),
        if (e.macs.isNotEmpty)
          uiMenuItem(
            'wake',
            tr('Accendi il PC'),
            icon: Icons.power_settings_new_rounded,
          ),
        uiMenuItem(
          'move',
          tr('Sposta in un\'azienda'),
          icon: Icons.drive_file_move_outline,
        ),
        uiMenuItem('copy', tr('Copia l\'ID'), icon: Icons.copy_rounded),
        if (data.onShortcut != null)
          uiMenuItem(
            'shortcut',
            tr('Collegamento sul desktop'),
            icon: Icons.add_to_home_screen_rounded,
          ),
        uiMenuItem('edit', tr('Modifica'), icon: Icons.edit_outlined),
        uiMenuItem(
          'remove',
          tr('Rimuovi dalla rubrica'),
          icon: Icons.delete_outline_rounded,
          color: Ui.danger,
        ),
      ],
    );
  }
}

class _Star extends StatelessWidget {
  const _Star(this.book, this.entry);
  final AddressBook book;
  final BookEntry entry;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tr('Preferito'),
    visualDensity: VisualDensity.compact,
    onPressed: () => book.put(entry..favorite = !entry.favorite),
    color: entry.favorite ? Ui.accent : Ui.muted,
    icon: Icon(
      entry.favorite ? Icons.star_rounded : Icons.star_border_rounded,
      size: 18,
    ),
  );
}

/// Dispositivo che si può trascinare su un'azienda o su una sede.
class _Dragged extends StatelessWidget {
  const _Dragged(this.entry, {required this.enabled, required this.child});
  final BookEntry entry;
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return Draggable<BookEntry>(
      data: entry,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Material(
        color: Ui.surfaceAlt,
        elevation: 8,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.computer_rounded, size: 17, color: Ui.accent),
              const SizedBox(width: 10),
              Text(
                entry.label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Ui.text,
                ),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.4, child: child),
      child: child,
    );
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard(this.data, this.entry, {required this.drag});
  final BookContext data;
  final BookEntry entry;
  final bool drag;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final presence = data.presence.of(e.id);
    return _Dragged(
      e,
      enabled: drag,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 8),
        decoration: BoxDecoration(
          color: Ui.surfaceAlt,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _DeviceIcon(e, presence),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _detail(e, presence),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: Ui.muted),
                      ),
                    ],
                  ),
                ),
                _Star(data.book, e),
              ],
            ),
            if (e.tags.isNotEmpty || e.notes.isNotEmpty) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: e.tags.isNotEmpty
                    ? Row(
                        children: [
                          for (final t in e.tags.take(3))
                            Flexible(
                              child: Padding(
                                padding: const EdgeInsets.only(right: 5),
                                child: _TagChip(t),
                              ),
                            ),
                        ],
                      )
                    : Text(
                        e.notes.replaceAll('\n', ' '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: Ui.muted),
                      ),
              ),
            ],
            const Spacer(),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () => data.onOpen(e, OpenMode.control),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      backgroundColor: Ui.accent.withValues(alpha: 0.14),
                      foregroundColor: Ui.accent,
                    ),
                    child: Text(
                      tr('Connetti'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: tr('Solo guardare'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => data.onOpen(e, OpenMode.view),
                  icon: const Icon(Icons.visibility_outlined, size: 18),
                ),
                IconButton(
                  tooltip: tr('Trasferisci file'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => data.onOpen(e, OpenMode.files),
                  icon: const Icon(Icons.folder_copy_outlined, size: 17),
                ),
                _DeviceMenu(data, e),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Titolo di un gruppo nella schermata iniziale, con il rimando a tutti.
class _HomeLabel extends StatelessWidget {
  const _HomeLabel(this.text, {this.more, this.onMore});
  final String text;
  final String? more;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 36),
    child: Row(
      children: [
        const SizedBox(width: 2),
        Expanded(child: UiLabel(text)),
        if (more != null)
          TextButton(
            onPressed: onMore,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            child: Text(more!, style: const TextStyle(fontSize: 12.5)),
          ),
      ],
    ),
  );
}

/// Telefono o email dell'azienda, da toccare per chiamare o scrivere.
class _ContactLink extends StatelessWidget {
  const _ContactLink({
    required this.icon,
    required this.text,
    required this.onTap,
  });
  final IconData icon;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: Ui.accent),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Ui.text,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Dispositivo su una riga: un tocco e si apre.
class DeviceRow extends StatelessWidget {
  const DeviceRow(this.data, this.entry, {super.key, this.drag = false});
  final BookContext data;
  final BookEntry entry;
  final bool drag;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final presence = data.presence.of(e.id);
    return _Dragged(
      e,
      enabled: drag,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Material(
          color: Ui.surfaceAlt,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => data.onOpen(e, OpenMode.control),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 2, 8),
              child: Row(
                children: [
                  _DeviceIcon(e, presence),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.label,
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
                            _detail(e, presence),
                            ...e.tags.take(2),
                          ].where((t) => t.isNotEmpty).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Ui.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _Star(data.book, e),
                  _DeviceMenu(data, e, full: true),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Nothing extends StatelessWidget {
  const _Nothing(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        const Icon(Icons.devices_other_rounded, size: 30, color: Ui.muted),
        const SizedBox(height: 10),
        Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, color: Ui.muted),
        ),
      ],
    ),
  );
}

class _Welcome extends StatelessWidget {
  const _Welcome(this.book);
  final AddressBook book;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Organizza i dispositivi per azienda'),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          tr(
            'Crea un\'azienda per ogni cliente, dividila in sedi o reparti e tieni a portata di mano contatti, dispositivi e tempo di assistenza. I dispositivi a cui ti colleghi si aggiungono da soli.',
          ),
          style: const TextStyle(fontSize: 13, height: 1.45, color: Ui.muted),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => unawaited(editCompany(context, book)),
              style: Ui.outlined(color: Ui.accent),
              icon: const Icon(Icons.add_business_rounded, size: 17),
              label: Text(tr('Nuova azienda')),
            ),
            OutlinedButton.icon(
              onPressed: () => unawaited(_importBook(context, book)),
              style: Ui.outlined(),
              icon: const Icon(Icons.content_paste_go_rounded, size: 17),
              label: Text(tr('Importa dagli appunti')),
            ),
          ],
        ),
      ],
    ),
  );
}

/// Aziende e dispositivi recenti dentro una pagina che scorre: la prima
/// schermata del telefono e delle finestre strette.
class CompaniesSection extends StatefulWidget {
  const CompaniesSection(this.data, {super.key});
  final BookContext data;

  @override
  State<CompaniesSection> createState() => _CompaniesSectionState();
}

class _CompaniesSectionState extends State<CompaniesSection> {
  static const int _maxFound = 30;
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _open(BookFilter filter) => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CompanyScreen(widget.data, filter),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.data.listenable,
    builder: (context, _) {
      final data = widget.data;
      final book = data.book;
      final query = _query.text.trim();
      final loose = book.count('');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Aziende e dispositivi'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              IconButton(
                tooltip: tr('Aggiungi dispositivo'),
                onPressed: () => unawaited(editEntry(context, book)),
                icon: const Icon(Icons.add_rounded, size: 21),
              ),
              _BookMenu(book),
            ],
          ),
          if (book.entries.isEmpty && book.companies.isEmpty)
            _Welcome(book)
          else ...[
            if (book.entries.length > 4) ...[
              const SizedBox(height: 6),
              TextField(
                controller: _query,
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: tr('Cerca nome, sede, etichetta o ID'),
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: tr('Cancella'),
                          onPressed: () => setState(_query.clear),
                          icon: const Icon(Icons.close_rounded, size: 17),
                        ),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ],
            const SizedBox(height: 12),
            if (query.isNotEmpty)
              ..._found(book.search(query))
            else ...[
              if (book.entries.isNotEmpty) ...[
                _HomeLabel(
                  tr('Accesso rapido'),
                  more: book.entries.length > 3
                      ? tr('Tutti i dispositivi ({n})', {
                          'n': book.entries.length,
                        })
                      : null,
                  onMore: () => _open(BookFilter.all),
                ),
                for (final e in book.search('').take(3)) DeviceRow(data, e),
                const SizedBox(height: 8),
              ],
              if (book.companies.isNotEmpty) _HomeLabel(tr('Aziende')),
              for (final c in book.companies) _card(c),
              if (loose > 0 && book.companies.isNotEmpty) _card(null),
              const SizedBox(height: 2),
              OutlinedButton.icon(
                onPressed: () async {
                  final name = await editCompany(context, book);
                  if (name != null && context.mounted) {
                    _open(BookFilter.company(name));
                  }
                },
                style: Ui.outlined(),
                icon: const Icon(Icons.add_business_rounded, size: 17),
                label: Text(tr('Nuova azienda')),
              ),
            ],
          ],
        ],
      );
    },
  );

  Iterable<Widget> _found(List<BookEntry> found) sync* {
    if (found.isEmpty) {
      yield _Nothing(tr('Nessun dispositivo corrisponde alla ricerca.'));
      return;
    }
    for (final e in found.take(_maxFound)) {
      yield DeviceRow(widget.data, e);
    }
    if (found.length > _maxFound) {
      yield TextButton(
        onPressed: () => _open(BookFilter.all),
        child: Text(tr('Mostra altri {n}', {'n': found.length - _maxFound})),
      );
    }
  }

  Widget _card(Company? c) {
    final data = widget.data;
    final name = c?.name ?? '';
    final ids = [
      for (final e in data.book.entries)
        if (e.company == name) e.id,
    ];
    final online = data.presence.online(ids);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Ui.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Ui.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _open(
            c == null
                ? const BookFilter(BookScope.loose)
                : BookFilter.company(name),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
            child: Row(
              children: [
                CompanyAvatar(c, size: 44),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c?.name ?? tr('Senza azienda'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          if (c != null && c.sites.isNotEmpty)
                            _sites(c.sites.length),
                          _devices(ids.length),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Ui.muted),
                      ),
                    ],
                  ),
                ),
                if (online > 0) ...[
                  const SizedBox(width: 8),
                  _Dot(_online),
                  const SizedBox(width: 5),
                  Text(
                    '$online',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: _online,
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: Ui.muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
