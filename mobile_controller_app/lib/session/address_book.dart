import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'merge.dart';

String _text(Map<dynamic, dynamic> map, String key, int max) {
  final v = map[key];
  if (v is! String) return '';
  final text = v.trim();
  return text.length > max ? text.substring(0, max) : text;
}

/// Una sede di un'azienda.
class CompanySite {
  CompanySite(this.name, {this.address = ''});
  String name;
  String address;

  Map<String, dynamic> toJson() => {
    'name': name,
    if (address.isNotEmpty) 'address': address,
  };

  static CompanySite? fromJson(Object? value) {
    if (value is! Map) return null;
    final name = _text(value, 'name', 60);
    return name.isEmpty
        ? null
        : CompanySite(name, address: _text(value, 'address', 200));
  }
}

/// Un'azienda (o cliente, o gruppo) con le sue sedi e chi chiamare.
class Company {
  Company(
    this.name, {
    this.color = 0,
    this.contact = '',
    this.phone = '',
    this.email = '',
    this.notes = '',
    this.rate = 0,
    List<CompanySite>? sites,
  }) : sites = sites ?? [];

  String name;

  /// Posizione nella tavolozza dell'interfaccia.
  int color;
  String contact;
  String phone;
  String email;
  String notes;

  /// Tariffa oraria per il rapporto, 0 = nessuna.
  double rate;
  final List<CompanySite> sites;

  CompanySite? site(String name) {
    final wanted = name.toLowerCase();
    for (final s in sites) {
      if (s.name.toLowerCase() == wanted) return s;
    }
    return null;
  }

  /// Una o due lettere per il riquadro colorato.
  String get initials {
    final words = name
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return '?';
    String first(String w) => String.fromCharCode(w.runes.first);
    return (words.length == 1
            ? first(words[0])
            : first(words[0]) + first(words[1]))
        .toUpperCase();
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'color': color,
    if (contact.isNotEmpty) 'contact': contact,
    if (phone.isNotEmpty) 'phone': phone,
    if (email.isNotEmpty) 'email': email,
    if (notes.isNotEmpty) 'notes': notes,
    if (rate > 0) 'rate': rate,
    'sites': [for (final s in sites) s.toJson()],
  };

  static Company? fromJson(Object? value) {
    if (value is! Map) return null;
    final name = _text(value, 'name', 60);
    if (name.isEmpty) return null;
    final rate = value['rate'];
    final company = Company(
      name,
      color: value['color'] is int ? (value['color'] as int).abs() : 0,
      contact: _text(value, 'contact', 80),
      phone: _text(value, 'phone', 40),
      email: _text(value, 'email', 120),
      notes: _text(value, 'notes', 1000),
      rate: rate is num && rate.isFinite && rate > 0 ? rate.toDouble() : 0,
    );
    if (value['sites'] is List) {
      for (final raw in value['sites'] as List) {
        final site = CompanySite.fromJson(raw);
        if (site != null && company.site(site.name) == null) {
          company.sites.add(site);
        }
      }
    }
    return company;
  }
}

/// Un dispositivo salvato.
class BookEntry {
  final int id;
  String name;

  /// Azienda a cui appartiene. Vuoto = senza azienda.
  String company;

  /// Sede dentro l'azienda. Vuoto = senza sede.
  String site;
  List<String> tags;
  String notes;
  bool favorite;
  String os;
  List<String> macs;

  /// Server su cui è registrato, vuoto = quello in uso.
  String server;
  int port;
  int codec;
  DateTime? lastConnected;

  /// Password salvata, solo in memoria: su disco va quella protetta.
  String password;

  BookEntry({
    required this.id,
    this.name = '',
    this.company = '',
    this.site = '',
    this.tags = const [],
    this.notes = '',
    this.favorite = false,
    this.os = '',
    this.macs = const [],
    this.server = '',
    this.port = 0,
    this.codec = 0,
    this.lastConnected,
    this.password = '',
  });

  String get label => name.isNotEmpty ? name : formatId(id);

  static String formatId(int id) {
    final s = id.toString().padLeft(9, '0');
    return '${s.substring(0, 3)} ${s.substring(3, 6)} ${s.substring(6)}';
  }

  /// Etichette scritte a mano, separate da virgole: senza doppioni.
  static List<String> parseTags(String text) {
    final out = <String>[];
    for (final raw in text.split(RegExp(r'[,;\n]'))) {
      final tag = raw.trim().replaceFirst(RegExp(r'^#+'), '');
      if (tag.isEmpty || tag.length > 24 || out.length >= 8) continue;
      if (!out.any((t) => t.toLowerCase() == tag.toLowerCase())) out.add(tag);
    }
    return out;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'company': company,
    'site': site,
    if (tags.isNotEmpty) 'tags': tags,
    'notes': notes,
    'fav': favorite,
    'os': os,
    'macs': macs,
    'server': server,
    'port': port,
    'codec': codec,
    'last': lastConnected?.toIso8601String(),
  };

  static BookEntry? fromJson(Object? value) {
    if (value is! Map || value['id'] is! int) return null;
    final id = value['id'] as int;
    if (id < 100000000 || id > 999999999) return null;
    // Fino alla 2.3.0 c'era un solo livello: quelle sedi diventano aziende.
    final old = !value.containsKey('company');
    return BookEntry(
      id: id,
      name: _text(value, 'name', 80),
      company: _text(value, old ? 'site' : 'company', 60),
      site: old ? '' : _text(value, 'site', 60),
      tags: value['tags'] is List
          ? parseTags((value['tags'] as List).whereType<String>().join(','))
          : const [],
      notes: _text(value, 'notes', 1000),
      favorite: value['fav'] == true,
      os: _text(value, 'os', 20),
      macs: [
        if (value['macs'] is List)
          for (final m in value['macs'] as List)
            if (m is String && parseMac(m) != null) m,
      ],
      server: _text(value, 'server', 200),
      port: value['port'] is int ? value['port'] as int : 0,
      codec: value['codec'] is int ? value['codec'] as int : 0,
      lastConnected: DateTime.tryParse(_text(value, 'last', 40)),
    );
  }
}

/// Rubrica divisa per aziende e sedi, uguale su PC e telefono.
class AddressBook extends ChangeNotifier {
  AddressBook(this._file, {this.protect, this.unprotect});

  final Future<File> Function() _file;

  /// Protezione delle password affidata al sistema; senza, non si salvano.
  final Future<Uint8List?> Function(Uint8List plain)? protect;
  final Future<Uint8List?> Function(Uint8List sealed)? unprotect;

  final List<BookEntry> entries = [];

  /// In ordine alfabetico.
  final List<Company> companies = [];

  /// Un'azienda ha cambiato nome (per il registro delle sessioni).
  void Function(String from, String to)? onRenamed;

  final Map<int, String> _sealed = {};

  /// Password contenuta in ogni voce di [_sealed]: se non cambia non si
  /// protegge di nuovo.
  final Map<int, String> _sealedPlain = {};

  /// Ultimo testo letto o scritto: se su disco ce n'è un altro, l'ha scritto
  /// un'altra finestra.
  String? _disk;

  /// Password che questo dispositivo non riesce ad aprire: restano com'erano.
  final Set<int> _locked = {};
  Future<bool> _saving = Future.value(true);
  bool loaded = false;
  bool _disposed = false;

  Company? company(String name) {
    final wanted = name.trim().toLowerCase();
    if (wanted.isEmpty) return null;
    for (final c in companies) {
      if (c.name.toLowerCase() == wanted) return c;
    }
    return null;
  }

  BookEntry? find(int id) {
    for (final e in entries) {
      if (e.id == id) return e;
    }
    return null;
  }

  int count(String company) =>
      entries.where((e) => e.company == company).length;

  /// Etichette usate, dalla più frequente.
  List<String> get tags {
    final uses = <String, int>{};
    for (final e in entries) {
      for (final t in e.tags) {
        uses[t] = (uses[t] ?? 0) + 1;
      }
    }
    return uses.keys.toList()..sort((a, b) {
      final n = uses[b]!.compareTo(uses[a]!);
      return n != 0 ? n : a.toLowerCase().compareTo(b.toLowerCase());
    });
  }

  /// Preferiti e recenti prima; [company] null = tutte, vuota = senza azienda.
  List<BookEntry> search(
    String query, {
    String? company,
    bool favorites = false,
    String? tag,
  }) {
    final words = query.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    final digits = query.replaceAll(RegExp(r'\s'), '');
    final result = entries.where((e) {
      if (company != null && e.company != company) return false;
      if (favorites && !e.favorite) return false;
      if (tag != null && !e.tags.contains(tag)) return false;
      if (words.isEmpty) return true;
      if (digits.isNotEmpty && '${e.id}'.contains(digits)) return true;
      final text =
          '${e.name} ${e.company} ${e.site} ${e.tags.join(' ')} ${e.notes} ${e.os}'
              .toLowerCase();
      return words.every(text.contains);
    }).toList();
    result.sort(_order);
    return result;
  }

  static int _order(BookEntry a, BookEntry b) {
    if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
    final la = a.lastConnected, lb = b.lastConnected;
    if (la != null && lb != null) return lb.compareTo(la);
    if (la != null || lb != null) return la != null ? -1 : 1;
    return a.label.toLowerCase().compareTo(b.label.toLowerCase());
  }

  void _sort() {
    int byName(String a, String b) =>
        a.toLowerCase().compareTo(b.toLowerCase());
    companies.sort((a, b) => byName(a.name, b.name));
    for (final c in companies) {
      c.sites.sort((a, b) => byName(a.name, b.name));
    }
  }

  /// L'azienda con quel nome, creata se manca.
  Company _ensure(String name) {
    final found = company(name);
    if (found != null) return found;
    final created = Company(name.trim(), color: _nextColor());
    companies.add(created);
    return created;
  }

  /// Il colore meno usato, così due aziende vicine si distinguono.
  int _nextColor() {
    var best = 0, uses = 1 << 30;
    for (var i = 0; i < 8; i++) {
      final n = companies.where((c) => c.color % 8 == i).length;
      if (n < uses) {
        best = i;
        uses = n;
      }
    }
    return best;
  }

  /// Collega il dispositivo ad azienda e sede esistenti, creandole se servono.
  void _adopt(BookEntry e) {
    if (e.company.trim().isEmpty) {
      e
        ..company = ''
        ..site = '';
      return;
    }
    final c = _ensure(e.company);
    e.company = c.name;
    if (e.site.trim().isEmpty) {
      e.site = '';
      return;
    }
    var site = c.site(e.site.trim());
    if (site == null) c.sites.add(site = CompanySite(e.site.trim()));
    e.site = site.name;
  }

  void _changed() {
    _sort();
    if (_disposed) return;
    notifyListeners();
    unawaited(save());
  }

  Future<void> load() async {
    try {
      final file = await _file();
      if (await file.exists()) {
        final text = await file.readAsString();
        final data = jsonDecode(text);
        if (data is Map) {
          merge(data, notify: false);
          final sealed = data['secrets'];
          if (sealed is Map) {
            for (final e in entries) {
              await _unseal(e, sealed['${e.id}']);
            }
          }
          _disk = text;
        }
      }
    } catch (_) {
      // Rubrica illeggibile: si conserva la copia e si riparte vuoti.
      try {
        final file = await _file();
        await file.copy('${file.path}.rotta');
      } catch (_) {}
    }
    loaded = true;
    if (!_disposed) notifyListeners();
  }

  /// Apre la password protetta di un dispositivo.
  Future<void> _unseal(BookEntry entry, Object? sealed) async {
    if (sealed is! String || unprotect == null) return;
    _sealed[entry.id] = sealed;
    Uint8List? plain;
    try {
      plain = await unprotect!(base64Decode(sealed));
    } catch (_) {}
    if (plain == null) {
      _locked.add(entry.id);
      return;
    }
    _locked.remove(entry.id);
    entry.password = utf8.decode(plain, allowMalformed: true);
    _sealedPlain[entry.id] = entry.password;
  }

  /// La password protetta com'è su disco, o un segno che è cambiata.
  String _sealedOf(BookEntry e) {
    if (e.password.isEmpty) {
      return _locked.contains(e.id) ? _sealed[e.id] ?? '' : '';
    }
    return e.password == _sealedPlain[e.id] ? _sealed[e.id] ?? '*' : '*';
  }

  static ({Map<String, String> companies, Map<int, String> entries}) _copyOf(
    String text,
  ) {
    final data = jsonDecode(text) as Map;
    final secrets = data['secrets'] is Map ? data['secrets'] as Map : const {};
    return (
      companies: {
        for (final raw in data['companies'] as List? ?? const [])
          if (Company.fromJson(raw) case final c?)
            c.name: jsonEncode(c.toJson()),
      },
      entries: {
        for (final raw in data['entries'] as List? ?? const [])
          if (BookEntry.fromJson(raw) case final e?)
            e.id: jsonEncode([e.toJson(), secrets['${e.id}'] ?? '']),
      },
    );
  }

  /// Prende quello che un'altra finestra ha scritto dopo di noi.
  Future<void> _absorb() async {
    final base = _disk ?? '{}';
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final text = await file.readAsString();
      if (text == base) return;
      final before = _copyOf(base);
      final theirs = _copyOf(text);
      final mineCompanies = {
        for (final c in companies) c.name: jsonEncode(c.toJson()),
      };
      final mineEntries = {
        for (final e in entries) e.id: jsonEncode([e.toJson(), _sealedOf(e)]),
      };
      final newCompanies = mergeCopies(
        before.companies,
        mineCompanies,
        theirs.companies,
      );
      final newEntries = mergeCopies(
        before.entries,
        mineEntries,
        theirs.entries,
      );
      companies.removeWhere((c) => !newCompanies.containsKey(c.name));
      newCompanies.forEach((name, json) {
        if (json == mineCompanies[name]) return;
        companies
          ..removeWhere((c) => c.name == name)
          ..add(Company.fromJson(jsonDecode(json))!);
      });
      entries.removeWhere((e) => !newEntries.containsKey(e.id));
      for (final MapEntry(key: id, value: json) in newEntries.entries) {
        if (json == mineEntries[id]) continue;
        final data = jsonDecode(json) as List;
        final entry = BookEntry.fromJson(data[0])!;
        await _unseal(entry, data[1] == '' ? null : data[1]);
        final i = entries.indexWhere((e) => e.id == id);
        if (i < 0) {
          entries.add(entry);
        } else {
          entries[i] = entry;
        }
      }
      for (final e in entries) {
        _adopt(e);
      }
      _disk = text;
      _sort();
      if (!_disposed) notifyListeners();
    } catch (_) {
      // Scritta a metà o rovinata: vale quella di questa finestra.
    }
  }

  /// Da chiamare quando si torna su questa finestra.
  Future<void> refresh() => _saving = _saving.then((ok) async {
    try {
      if (loaded) await exclusively(await _file(), _absorb);
    } catch (_) {}
    return ok;
  });

  /// Aggiunge o aggiorna; restituisce quanti dispositivi sono nuovi.
  int merge(Map<dynamic, dynamic> data, {bool notify = true}) {
    var added = 0;
    if (data['companies'] is List) {
      for (final raw in data['companies'] as List) {
        final c = Company.fromJson(raw);
        if (c == null) continue;
        final old = company(c.name);
        if (old == null) {
          companies.add(c);
          continue;
        }
        if (old.contact.isEmpty) old.contact = c.contact;
        if (old.phone.isEmpty) old.phone = c.phone;
        if (old.email.isEmpty) old.email = c.email;
        if (old.notes.isEmpty) old.notes = c.notes;
        if (old.rate == 0) old.rate = c.rate;
        for (final s in c.sites) {
          if (old.site(s.name) == null) old.sites.add(s);
        }
      }
    } else if (data['sites'] is List) {
      for (final s in data['sites'] as List) {
        if (s is String && s.trim().isNotEmpty) _ensure(s);
      }
    }
    if (data['entries'] is List) {
      for (final raw in data['entries'] as List) {
        final entry = BookEntry.fromJson(raw);
        if (entry == null) continue;
        final old = find(entry.id);
        if (old == null) {
          _adopt(entry);
          entries.add(entry);
          added++;
          continue;
        }
        // Chi importa non perde quello che ha già scritto.
        if (old.name.isEmpty) old.name = entry.name;
        if (old.company.isEmpty) {
          old
            ..company = entry.company
            ..site = entry.site;
          _adopt(old);
        }
        if (old.tags.isEmpty) old.tags = entry.tags;
        if (old.notes.isEmpty) old.notes = entry.notes;
        if (old.macs.isEmpty) old.macs = entry.macs;
        if (old.server.isEmpty) {
          old
            ..server = entry.server
            ..port = entry.port;
        }
      }
    }
    _sort();
    if (notify) _changed();
    return added;
  }

  /// Per passare la rubrica, o una sola azienda, a un altro dispositivo: mai
  /// le password.
  String export({String? company}) =>
      const JsonEncoder.withIndent('  ').convert({
        'app': 'infinityremote',
        'v': 2,
        'companies': [
          for (final c in companies)
            if (company == null || c.name == company) c.toJson(),
        ],
        'entries': [
          for (final e in entries)
            if (company == null || e.company == company) e.toJson(),
        ],
      });

  /// Quanti dispositivi nuovi, null se il testo non è una rubrica.
  int? import(String text) {
    try {
      final data = jsonDecode(text);
      if (data is! Map || data['entries'] is! List) return null;
      return merge(data);
    } catch (_) {
      return null;
    }
  }

  void put(BookEntry entry) {
    final i = entries.indexWhere((e) => e.id == entry.id);
    if (i < 0) {
      entries.add(entry);
    } else {
      entries[i] = entry;
    }
    _adopt(entry);
    _changed();
  }

  /// Sposta un dispositivo in un'azienda e, se serve, in una sua sede.
  void move(BookEntry entry, String company, [String site = '']) {
    if (entry.company == company && entry.site == site) return;
    entry
      ..company = company
      ..site = site;
    put(entry);
  }

  void remove(int id) {
    entries.removeWhere((e) => e.id == id);
    _sealed.remove(id);
    _sealedPlain.remove(id);
    _locked.remove(id);
    _changed();
  }

  /// Nuova azienda, o modifica di quella chiamata [old]. Falso se il nome è
  /// vuoto o già preso.
  bool putCompany(Company company, {String? old}) {
    final name = company.name.trim();
    if (name.isEmpty) return false;
    company.name = name;
    final same = this.company(name);
    final current = old == null ? null : this.company(old);
    if (same != null && same != current) return false;
    if (current != null) {
      final i = companies.indexOf(current);
      companies[i] = company;
      if (old != name) {
        for (final e in entries) {
          if (e.company == old) e.company = name;
        }
        onRenamed?.call(old!, name);
      }
    } else {
      companies.add(company);
    }
    _changed();
    return true;
  }

  int get suggestedColor => _nextColor();

  /// I dispositivi restano, senza azienda.
  void removeCompany(String name) {
    companies.removeWhere((c) => c.name == name);
    for (final e in entries) {
      if (e.company != name) continue;
      e
        ..company = ''
        ..site = '';
    }
    _changed();
  }

  /// Aggiunge una sede o modifica quella chiamata [old]. Falso se il nome è
  /// vuoto o già preso.
  bool putSite(String company, CompanySite site, {String? old}) {
    final owner = this.company(company);
    final name = site.name.trim();
    if (owner == null || name.isEmpty) return false;
    site.name = name;
    final same = owner.site(name);
    final current = old == null ? null : owner.site(old);
    if (same != null && same != current) return false;
    if (current != null) {
      owner.sites[owner.sites.indexOf(current)] = site;
      for (final e in entries) {
        if (e.company == owner.name && e.site == old) e.site = name;
      }
    } else {
      owner.sites.add(site);
    }
    _changed();
    return true;
  }

  /// I dispositivi restano nell'azienda, senza sede.
  void removeSite(String company, String name) {
    this.company(company)?.sites.removeWhere((s) => s.name == name);
    for (final e in entries) {
      if (e.company == company && e.site == name) e.site = '';
    }
    _changed();
  }

  /// Falso se qualcosa, password comprese, non è stato salvato.
  Future<bool> save() => _saving = _saving.then((_) async {
    try {
      final file = await _file();
      return await exclusively(file, () => _write(file));
    } catch (_) {
      return false;
    }
  });

  Future<bool> _write(File file) async {
    await _absorb();
    final secrets = <String, String>{};
    var complete = true;
    for (final e in entries) {
      final kept = _sealed[e.id];
      if (e.password.isEmpty || protect == null) {
        if (kept != null && _locked.contains(e.id)) {
          secrets['${e.id}'] = kept;
        }
        continue;
      }
      if (kept != null && e.password == _sealedPlain[e.id]) {
        secrets['${e.id}'] = kept;
        continue;
      }
      final plain = e.password;
      final sealed = await protect!(Uint8List.fromList(utf8.encode(plain)));
      final value = sealed == null ? kept : base64Encode(sealed);
      if (value == null) {
        complete = false;
        continue;
      }
      secrets['${e.id}'] = _sealed[e.id] = value;
      if (sealed != null) _sealedPlain[e.id] = plain;
    }
    final text = jsonEncode({
      'v': 2,
      'companies': [for (final c in companies) c.toJson()],
      'entries': [for (final e in entries) e.toJson()],
      'secrets': secrets,
    });
    await replaceFile(file, text);
    _disk = text;
    return complete;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

Uint8List? parseMac(String text) {
  final hex = text.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
  if (hex.length != 12) return null;
  return Uint8List.fromList([
    for (var i = 0; i < 12; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

/// Pacchetto di accensione: sei FF e sedici volte l'indirizzo della scheda.
Uint8List wakePacket(Uint8List mac) {
  final out = Uint8List(102)..fillRange(0, 6, 0xFF);
  for (var i = 0; i < 16; i++) {
    out.setRange(6 + i * 6, 12 + i * 6, mac);
  }
  return out;
}

/// Accende un PC spento sulla stessa rete. Falso se manca l'indirizzo.
Future<bool> wakeOnLan(List<String> macs) async {
  final packets = [
    for (final m in macs)
      if (parseMac(m) case final mac?) wakePacket(mac),
  ];
  if (packets.isEmpty) return false;
  final targets = {InternetAddress('255.255.255.255')};
  try {
    // Con più schede il broadcast generico esce da una sola: si aggiunge
    // quello di ogni rete domestica (/24).
    for (final i in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      for (final a in i.addresses) {
        final p = a.address.split('.');
        targets.add(InternetAddress('${p[0]}.${p[1]}.${p[2]}.255'));
      }
    }
  } catch (_) {}
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  socket.broadcastEnabled = true;
  try {
    for (var round = 0; round < 3; round++) {
      for (final target in targets) {
        for (final packet in packets) {
          try {
            socket.send(packet, target, 9);
          } catch (_) {}
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  } finally {
    socket.close();
  }
  return true;
}
