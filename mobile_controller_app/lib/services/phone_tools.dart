import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../session/file_transfer.dart';

/// File, nome e password del telefono (lato Android in PhoneTools.kt).
class PhoneTools {
  static const MethodChannel channel = MethodChannel(
    'com.remotecontrol/phone_tools',
  );

  static Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await channel.invokeMethod<T>(method, args);
    } catch (_) {
      return null;
    }
  }

  static Future<String> deviceName() async =>
      await _call<String>('deviceName') ?? 'Android';

  static Future<Uint8List?> protect(Uint8List data) =>
      _call<Uint8List>('protect', {'data': data});

  static Future<Uint8List?> unprotect(Uint8List data) =>
      _call<Uint8List>('unprotect', {'data': data});

  /// File scelti con il selettore di Android.
  static Future<List<TransferSource>> pickFiles() async => [
    for (final f in await _call<List<dynamic>>('pick') ?? const [])
      if (f is Map)
        _PickedFile(
          f['uri'] as String,
          f['name'] as String,
          (f['size'] as num).toInt(),
        ),
  ];

  /// Apre il telefono ('tel') o la posta ('mailto') già compilati: chiamare o
  /// scrivere resta una scelta dell'utente.
  static Future<bool> contact(String kind, String value) async =>
      await _call<bool>('contact', {'kind': kind, 'value': value.trim()}) ??
      false;

  /// Salva un testo in Download/InfinityRemote; null se non riesce.
  static Future<String?> saveText(String text, String name) async {
    try {
      final file = File('${(await getTemporaryDirectory()).path}/$name');
      await file.writeAsString(text, flush: true);
      return await const PhoneFiles().publish(file, [name]);
    } catch (_) {
      return null;
    }
  }

  /// Apre un file ricevuto con l'app adatta.
  static Future<bool> openReceived(String savedPath) async {
    final uri = PhoneFiles.uris[savedPath] ?? '';
    return uri.isNotEmpty &&
        (await _call<bool>('openReceived', {'uri': uri}) ?? false);
  }
}

class _PickedFile extends TransferSource {
  _PickedFile(this._uri, this.relative, this.size);

  final String _uri;
  @override
  final String relative;
  @override
  final int size;
  @override
  int get modified => 0;
  int? _handle;

  @override
  Future<void> open() async {
    try {
      _handle = await PhoneTools.channel.invokeMethod<int>('open', {
        'uri': _uri,
      });
    } catch (_) {
      throw const TransferException('notfound');
    }
  }

  @override
  Future<Uint8List> read(int offset, int length) async {
    try {
      return await PhoneTools.channel.invokeMethod<Uint8List>('read', {
            'handle': _handle,
            'offset': offset,
            'length': length,
          }) ??
          Uint8List(0);
    } catch (_) {
      throw const TransferException('io');
    }
  }

  @override
  Future<void> close() async {
    final handle = _handle;
    _handle = null;
    if (handle != null) {
      await PhoneTools._call<bool>('close', {'handle': handle});
    }
  }
}

/// Il telefono non si sfoglia da lontano: riceve i file in
/// Download/InfinityRemote e manda solo quelli scelti qui.
class PhoneFiles extends SharedFiles {
  const PhoneFiles();

  /// Dove si trova ogni file ricevuto, per poterlo aprire.
  static final Map<String, String> uris = {};

  @override
  bool get browsable => false;

  @override
  Future<String> inbox() async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/ricevuti');
    await dir.create(recursive: true);
    return dir.path;
  }

  @override
  Future<FsListing> list(String path) =>
      throw const TransferException('unsupported');

  @override
  Future<List<TreeFile>> tree(String path) =>
      throw const TransferException('unsupported');

  @override
  Future<void> delete(String path) =>
      throw const TransferException('unsupported');

  @override
  Future<String> publish(File file, List<String> parts) async {
    final reply = await PhoneTools._call<Map<dynamic, dynamic>>('publish', {
      'path': file.path,
      'folder': parts.sublist(0, parts.length - 1).join('/'),
      'name': parts.last,
    });
    final label = reply?['label'] as String?;
    if (label == null) throw const TransferException('io');
    uris[label] = reply?['uri'] as String? ?? '';
    return label;
  }
}
