/// Scorciatoie da mandare al PC controllato: molte, premute qui, le prende
/// Windows di questo PC oppure sul telefono non esistono proprio.
class KeyCombo {
  const KeyCombo(this.label, this.keys);
  final String label;

  /// Codici dei tasti di Windows, nell'ordine in cui si premono.
  final List<int> keys;

  static const int win = 0x5B;
  static const int ctrl = 0x11;
  static const int alt = 0x12;
  static const int shift = 0x10;

  static const List<KeyCombo> all = [
    KeyCombo('Win', [win]),
    KeyCombo('Alt + Tab', [alt, 0x09]),
    KeyCombo('Win + Tab', [win, 0x09]),
    KeyCombo('Win + D', [win, 0x44]),
    KeyCombo('Win + E', [win, 0x45]),
    KeyCombo('Win + R', [win, 0x52]),
    KeyCombo('Win + X', [win, 0x58]),
    KeyCombo('Win + I', [win, 0x49]),
    KeyCombo('Win + V', [win, 0x56]),
    KeyCombo('Win + Shift + S', [win, shift, 0x53]),
    KeyCombo('Ctrl + Shift + Esc', [ctrl, shift, 0x1B]),
    KeyCombo('Alt + F4', [alt, 0x73]),
    KeyCombo('Ctrl + C', [ctrl, 0x43]),
    KeyCombo('Ctrl + V', [ctrl, 0x56]),
    KeyCombo('Ctrl + Z', [ctrl, 0x5A]),
    KeyCombo('Ctrl + S', [ctrl, 0x53]),
    KeyCombo('Esc', [0x1B]),
    KeyCombo('F5', [0x74]),
    KeyCombo('F11', [0x7A]),
    KeyCombo('Stamp', [0x2C]),
  ];
}
