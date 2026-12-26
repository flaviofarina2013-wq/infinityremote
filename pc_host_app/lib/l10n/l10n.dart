import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'translations.dart';

/// Lingua dell'interfaccia. I testi in italiano fanno da chiave: una stringa
/// senza traduzione resta leggibile invece di mostrare un codice.
class L10n {
  static const String fallback = 'it';

  /// Codice -> nome scritto nella lingua stessa. Dopo l'italiano, l'ordine è
  /// quello delle colonne di [translations].
  static const Map<String, String> languages = {
    'it': 'Italiano',
    'en': 'English',
    'es': 'Español',
    'fr': 'Français',
    'de': 'Deutsch',
    'pt': 'Português',
    'ro': 'Română',
  };

  static final List<String> _columns = languages.keys.skip(1).toList();

  /// Lingua mostrata adesso.
  static final ValueNotifier<String> current = ValueNotifier(fallback);

  /// Scelta dell'utente; null = segue la lingua del sistema.
  static String? preference;

  static void setPreference(String? code) {
    preference = languages.containsKey(code) ? code : null;
    current.value = preference ?? resolve(PlatformDispatcher.instance.locales);
  }

  /// Prima lingua di sistema supportata, altrimenti inglese.
  static String resolve(List<Locale> locales) {
    for (final locale in locales) {
      if (languages.containsKey(locale.languageCode)) {
        return locale.languageCode;
      }
    }
    return 'en';
  }

  static String translate(
    String source,
    String code, [
    Map<String, Object> args = const {},
  ]) {
    final column = _columns.indexOf(code);
    var text = column < 0 ? source : translations[source]?[column] ?? source;
    args.forEach((name, value) => text = text.replaceAll('{$name}', '$value'));
    return text;
  }
}

/// Traduce [source] (italiano) nella lingua corrente; [args] riempie i
/// segnaposto `{nome}`.
String tr(String source, [Map<String, Object> args = const {}]) =>
    L10n.translate(source, L10n.current.value, args);
