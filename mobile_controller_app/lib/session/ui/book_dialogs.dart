import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../address_book.dart';
import 'kit.dart';

/// Un colore per azienda: chiari quanto basta per leggersi sul fondo scuro.
const List<Color> companyColors = [
  Color(0xFF4DD8FF),
  Color(0xFFFFB454),
  Color(0xFFB79CFF),
  Color(0xFF7BE495),
  Color(0xFFFF8FB1),
  Color(0xFFFFE066),
  Color(0xFFFF7A6B),
  Color(0xFFC8F751),
];

Color companyColor(Company? company) => company == null
    ? Ui.muted
    : companyColors[company.color % companyColors.length];

/// Riquadro colorato con le iniziali dell'azienda.
class CompanyAvatar extends StatelessWidget {
  const CompanyAvatar(this.company, {super.key, this.size = 36});

  /// Null = senza azienda.
  final Company? company;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = companyColor(company);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: company == null
            ? Icon(Icons.devices_other_rounded, size: size * 0.5, color: color)
            : Text(
                company!.initials,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: size * 0.38,
                  fontWeight: FontWeight.w800,
                  height: 1,
                  color: color,
                ),
              ),
      ),
    );
  }
}

Future<void> editEntry(
  BuildContext context,
  AddressBook book, {
  BookEntry? entry,
  String company = '',
  String site = '',
}) => showDialog<void>(
  context: context,
  useRootNavigator: false,
  builder: (_) =>
      _EntryDialog(book: book, entry: entry, company: company, site: site),
);

/// Nome dell'azienda salvata, null se si annulla.
Future<String?> editCompany(
  BuildContext context,
  AddressBook book, {
  Company? company,
}) => showDialog<String>(
  context: context,
  useRootNavigator: false,
  builder: (_) => _CompanyDialog(book: book, company: company),
);

Future<String?> editSite(
  BuildContext context,
  AddressBook book,
  String company, {
  CompanySite? site,
}) => showDialog<String>(
  context: context,
  useRootNavigator: false,
  builder: (_) => _SiteDialog(book: book, company: company, site: site),
);

Future<void> moveEntry(
  BuildContext context,
  AddressBook book,
  BookEntry entry,
) async {
  final target = await showDialog<(String, String)>(
    context: context,
    useRootNavigator: false,
    builder: (_) => _MoveDialog(book: book, entry: entry),
  );
  if (target == null) return;
  final (company, site) = target;
  book.move(entry, company, site);
}

Widget _field(
  TextEditingController controller,
  String label, {
  bool enabled = true,
  bool obscure = false,
  bool autofocus = false,
  int lines = 1,
  TextInputType? type,
  TextCapitalization caps = TextCapitalization.none,
  Widget? suffix,
  ValueChanged<String>? onChanged,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: TextField(
    controller: controller,
    enabled: enabled,
    obscureText: obscure,
    autofocus: autofocus,
    minLines: 1,
    maxLines: obscure ? 1 : lines,
    keyboardType: type,
    textCapitalization: caps,
    style: const TextStyle(fontSize: 13.5),
    decoration: InputDecoration(labelText: label, suffixIcon: suffix),
    onChanged: onChanged,
  ),
);

class _Dialog extends StatelessWidget {
  const _Dialog({
    required this.title,
    required this.children,
    required this.onSave,
    this.error,
  });
  final String title;
  final List<Widget> children;
  final VoidCallback onSave;
  final String? error;

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Ui.surface,
    scrollable: true,
    insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    title: Text(title, style: const TextStyle(fontSize: 17)),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 4),
          ...children,
          if (error case final text?) UiNote(text, color: Ui.danger),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        style: TextButton.styleFrom(foregroundColor: Ui.muted),
        child: Text(tr('Annulla')),
      ),
      TextButton(onPressed: onSave, child: Text(tr('Salva'))),
    ],
  );
}

class _CompanyDialog extends StatefulWidget {
  const _CompanyDialog({required this.book, this.company});
  final AddressBook book;
  final Company? company;

  @override
  State<_CompanyDialog> createState() => _CompanyDialogState();
}

class _CompanyDialogState extends State<_CompanyDialog> {
  late final Company? _old = widget.company;
  late final _name = TextEditingController(text: _old?.name);
  late final _contact = TextEditingController(text: _old?.contact);
  late final _phone = TextEditingController(text: _old?.phone);
  late final _email = TextEditingController(text: _old?.email);
  late final _notes = TextEditingController(text: _old?.notes);
  late final _rate = TextEditingController(
    text: _old == null || _old.rate == 0
        ? ''
        : _old.rate.toStringAsFixed(2).replaceFirst(RegExp(r'[.]?0+$'), ''),
  );
  late int _color = _old?.color ?? widget.book.suggestedColor;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _contact, _phone, _email, _notes, _rate]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final rate = _rate.text.trim().replaceAll(',', '.');
    final value = rate.isEmpty ? 0.0 : double.tryParse(rate);
    if (value == null || !value.isFinite || value < 0) {
      setState(() => _error = tr('Tariffa non valida.'));
      return;
    }
    final company = Company(
      _name.text.trim(),
      color: _color,
      contact: _contact.text.trim(),
      phone: _phone.text.trim(),
      email: _email.text.trim(),
      notes: _notes.text.trim(),
      rate: value,
      sites: _old?.sites,
    );
    if (!widget.book.putCompany(company, old: _old?.name)) {
      setState(
        () => _error = company.name.isEmpty
            ? tr('Scrivi il nome dell\'azienda.')
            : tr('C\'è già un\'azienda con questo nome.'),
      );
      return;
    }
    Navigator.of(context).pop(company.name);
  }

  @override
  Widget build(BuildContext context) => _Dialog(
    title: _old == null ? tr('Nuova azienda') : tr('Modifica azienda'),
    error: _error,
    onSave: _save,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CompanyAvatar(Company(_name.text, color: _color), size: 46),
          const SizedBox(width: 12),
          Expanded(
            child: _field(
              _name,
              tr('Nome dell\'azienda'),
              autofocus: true,
              caps: TextCapitalization.words,
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      ),
      const SizedBox(height: 2),
      // Una riga sola, a distanze uguali anche sui telefoni stretti.
      Row(
        children: [
          for (final (i, color) in companyColors.indexed)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == _color % companyColors.length,
                label: tr('Colore {n}', {'n': i + 1}),
                child: InkResponse(
                  radius: 20,
                  onTap: () => setState(() => _color = i),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Container(
                      height: 26,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                      child: i == _color % companyColors.length
                          ? const Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: Ui.onAccent,
                            )
                          : null,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 12),
      _field(_contact, tr('Referente'), caps: TextCapitalization.words),
      _field(_phone, tr('Telefono'), type: TextInputType.phone),
      _field(_email, tr('Email'), type: TextInputType.emailAddress),
      _field(_notes, tr('Note'), lines: 4, caps: TextCapitalization.sentences),
      _field(
        _rate,
        tr('Tariffa oraria per il rapporto (opzionale)'),
        type: const TextInputType.numberWithOptions(decimal: true),
      ),
    ],
  );
}

class _SiteDialog extends StatefulWidget {
  const _SiteDialog({required this.book, required this.company, this.site});
  final AddressBook book;
  final String company;
  final CompanySite? site;

  @override
  State<_SiteDialog> createState() => _SiteDialogState();
}

class _SiteDialogState extends State<_SiteDialog> {
  late final _name = TextEditingController(text: widget.site?.name);
  late final _address = TextEditingController(text: widget.site?.address);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  void _save() {
    final site = CompanySite(_name.text.trim(), address: _address.text.trim());
    if (!widget.book.putSite(widget.company, site, old: widget.site?.name)) {
      setState(
        () => _error = site.name.isEmpty
            ? tr('Scrivi il nome della sede.')
            : tr('C\'è già una sede con questo nome.'),
      );
      return;
    }
    Navigator.of(context).pop(site.name);
  }

  @override
  Widget build(BuildContext context) => _Dialog(
    title: widget.site == null ? tr('Nuova sede') : tr('Modifica sede'),
    error: _error,
    onSave: _save,
    children: [
      _field(
        _name,
        tr('Nome della sede o del reparto'),
        autofocus: true,
        caps: TextCapitalization.words,
      ),
      _field(
        _address,
        tr('Indirizzo (opzionale)'),
        lines: 2,
        caps: TextCapitalization.words,
      ),
    ],
  );
}

class _MoveDialog extends StatelessWidget {
  const _MoveDialog({required this.book, required this.entry});
  final AddressBook book;
  final BookEntry entry;

  @override
  Widget build(BuildContext context) {
    Widget row(Company? company, String site) {
      final here = entry.company == (company?.name ?? '') && entry.site == site;
      final nested = site.isNotEmpty;
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.of(context).pop((company?.name ?? '', site)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(nested ? 22 : 6, 8, 6, 8),
          child: Row(
            children: [
              if (nested)
                const Icon(Icons.place_outlined, size: 18, color: Ui.muted)
              else
                CompanyAvatar(company, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  nested ? site : company?.name ?? tr('Senza azienda'),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: nested ? FontWeight.w400 : FontWeight.w600,
                  ),
                ),
              ),
              if (here)
                const Icon(Icons.check_rounded, size: 18, color: Ui.accent),
            ],
          ),
        ),
      );
    }

    return AlertDialog(
      backgroundColor: Ui.surface,
      scrollable: true,
      title: Text(
        tr('Sposta {name}', {'name': entry.label}),
        style: const TextStyle(fontSize: 17),
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final c in book.companies) ...[
              row(c, ''),
              for (final s in c.sites) row(c, s.name),
            ],
            row(null, ''),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: Ui.muted),
          child: Text(tr('Annulla')),
        ),
      ],
    );
  }
}

class _EntryDialog extends StatefulWidget {
  const _EntryDialog({
    required this.book,
    this.entry,
    this.company = '',
    this.site = '',
  });
  final AddressBook book;
  final BookEntry? entry;
  final String company;
  final String site;

  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<_EntryDialog> {
  static const String _new = '\u0000';

  late final BookEntry? _old = widget.entry;
  late final _id = TextEditingController(
    text: _old == null ? '' : BookEntry.formatId(_old.id),
  );
  late final _name = TextEditingController(text: _old?.name);
  late final _tags = TextEditingController(text: _old?.tags.join(', '));
  late final _notes = TextEditingController(text: _old?.notes);
  late final _password = TextEditingController(text: _old?.password);
  late final _macs = TextEditingController(text: _old?.macs.join(', '));
  late final _server = TextEditingController(
    text: _old == null || _old.server.isEmpty
        ? ''
        : _old.port > 0
        ? '${_old.server}:${_old.port}'
        : _old.server,
  );
  late String _company = _old?.company ?? widget.company;
  late String _site = _old?.site ?? widget.site;
  bool _hidden = true;
  bool _more = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_id, _name, _tags, _notes, _password, _macs, _server]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickCompany(String? value) async {
    var chosen = value ?? '';
    if (chosen == _new) {
      final made = await editCompany(context, widget.book);
      if (!mounted) return;
      if (made == null) {
        setState(() {});
        return;
      }
      chosen = made;
    }
    setState(() {
      if (chosen != _company) _site = '';
      _company = chosen;
    });
  }

  Future<void> _pickSite(String? value) async {
    var chosen = value ?? '';
    if (chosen == _new) {
      final made = await editSite(context, widget.book, _company);
      if (!mounted) return;
      if (made == null) {
        setState(() {});
        return;
      }
      chosen = made;
    }
    setState(() => _site = chosen);
  }

  Future<void> _save() async {
    final digits = _id.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 9 || digits.startsWith('0')) {
      setState(
        () =>
            _error = tr('Inserisci un ID valido a 9 cifre (es. 123 456 789).'),
      );
      return;
    }
    final macs = [
      for (final m in _macs.text.split(RegExp(r'[,;\s]+')))
        if (m.isNotEmpty) m,
    ];
    if (macs.any((m) => parseMac(m) == null)) {
      setState(() {
        _more = true;
        _error = tr('Indirizzo MAC non valido.');
      });
      return;
    }
    final id = int.parse(digits);
    final entry = _old ?? widget.book.find(id) ?? BookEntry(id: id);
    final server = _server.text.trim();
    final colon = server.lastIndexOf(':');
    final port = colon > 0 ? int.tryParse(server.substring(colon + 1)) : null;
    entry
      ..name = _name.text.trim()
      ..company = _company
      ..site = _site
      ..tags = BookEntry.parseTags(_tags.text)
      ..notes = _notes.text.trim()
      ..password = _password.text
      ..macs = macs
      ..server = port == null ? server : server.substring(0, colon)
      ..port = port ?? 0;
    widget.book.put(entry);
    final saved = await widget.book.save();
    if (!mounted) return;
    Navigator.of(context).pop();
    if (!saved) {
      toast(
        context,
        tr('Password non salvata: questo dispositivo non può proteggerla.'),
      );
    }
  }

  Widget _choice({
    required String label,
    required String value,
    required String empty,
    required String create,
    required List<String> options,
    required ValueChanged<String?> onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: DropdownButtonFormField<String>(
      // Una scelta annullata riporta il campo al valore di prima.
      key: UniqueKey(),
      initialValue: value,
      isExpanded: true,
      dropdownColor: Ui.surfaceAlt,
      decoration: InputDecoration(labelText: label),
      style: const TextStyle(fontSize: 13.5, color: Ui.text),
      items: [
        DropdownMenuItem(
          value: '',
          child: Text(empty, style: const TextStyle(color: Ui.muted)),
        ),
        for (final o in options)
          DropdownMenuItem(
            value: o,
            child: Text(o, overflow: TextOverflow.ellipsis),
          ),
        DropdownMenuItem(
          value: _new,
          child: Text(create, style: const TextStyle(color: Ui.accent)),
        ),
      ],
      onChanged: onChanged,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final company = widget.book.company(_company);
    if (company == null) _company = _site = '';
    return _Dialog(
      title: _old == null
          ? tr('Aggiungi dispositivo')
          : tr('Modifica dispositivo'),
      error: _error,
      onSave: () => unawaited(_save()),
      children: [
        _field(
          _id,
          tr('ID dispositivo'),
          enabled: _old == null,
          autofocus: _old == null && _id.text.isEmpty,
          type: TextInputType.number,
        ),
        _field(_name, tr('Nome'), caps: TextCapitalization.sentences),
        _choice(
          label: tr('Azienda'),
          value: _company,
          empty: tr('Senza azienda'),
          create: tr('Nuova azienda'),
          options: [for (final c in widget.book.companies) c.name],
          onChanged: (v) => unawaited(_pickCompany(v)),
        ),
        if (company != null)
          _choice(
            label: tr('Sede'),
            value: company.site(_site) == null ? '' : _site,
            empty: tr('Senza sede'),
            create: tr('Nuova sede'),
            options: [for (final s in company.sites) s.name],
            onChanged: (v) => unawaited(_pickSite(v)),
          ),
        _field(
          _password,
          tr('Password salvata (opzionale)'),
          obscure: _hidden,
          suffix: IconButton(
            tooltip: _hidden ? tr('Mostra password') : tr('Nascondi password'),
            onPressed: () => setState(() => _hidden = !_hidden),
            icon: Icon(
              _hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded,
              size: 18,
            ),
          ),
        ),
        _field(_tags, tr('Etichette, separate da virgole')),
        _field(
          _notes,
          tr('Note'),
          lines: 3,
          caps: TextCapitalization.sentences,
        ),
        if (_more) ...[
          _field(_macs, tr('Indirizzo MAC per l\'accensione')),
          _field(_server, tr('Server diverso dal solito (opzionale)')),
        ] else
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _more = true),
              icon: const Icon(Icons.expand_more_rounded, size: 18),
              label: Text(tr('Accensione e server')),
            ),
          ),
      ],
    );
  }
}
