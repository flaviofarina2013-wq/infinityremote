import 'host_ui_prefs.dart';

/// Quali dispositivi possono collegarsi a questo PC. È un filtro in più: chi
/// entra deve comunque sapere la password.
class DeviceRules {
  DeviceRules({Set<int>? blocked, Set<int>? allowed, this.onlyAllowed = false})
    : blocked = blocked ?? {},
      allowed = allowed ?? {};

  static const String _key = 'devices';

  final Set<int> blocked;
  final Set<int> allowed;

  /// Solo quelli in [allowed]: tutti gli altri si rifiutano.
  bool onlyAllowed;

  bool accepts(int id) =>
      !blocked.contains(id) && (!onlyAllowed || allowed.contains(id));

  void block(int id, bool on) {
    if (on) {
      blocked.add(id);
      allowed.remove(id);
    } else {
      blocked.remove(id);
    }
  }

  void allow(int id, bool on) {
    if (on) {
      allowed.add(id);
      blocked.remove(id);
    } else {
      allowed.remove(id);
    }
  }

  factory DeviceRules.load() => DeviceRules.fromJson(HostUiPrefs.read(_key));

  factory DeviceRules.fromJson(Object? value) {
    final m = value is Map ? value : const {};
    Set<int> ids(String key) => {
      if (m[key] is List)
        for (final v in m[key] as List)
          if (v is int) v,
    };
    return DeviceRules(
      blocked: ids('blocked'),
      allowed: ids('allowed'),
      onlyAllowed: m['only'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'blocked': blocked.toList(),
    'allowed': allowed.toList(),
    'only': onlyAllowed,
  };

  void save() => HostUiPrefs.write(_key, toJson());
}
