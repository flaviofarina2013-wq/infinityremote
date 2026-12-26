/// Mappatura dei tasti di un gamepad Android sui comandi remoti esistenti
/// (mouse e tastiera Windows), senza modificare il protocollo.
///
/// Quando il controller gamepad è collegato al telefono:
/// - levetta sinistra: muove il puntatore del mouse;
/// - levetta destra verticale: rotella del mouse;
/// - A: click sinistro, B: click destro;
/// - X: Spazio, Y: Esc, Start: Invio, Select: Tab;
/// - L1: Ctrl, R1: Shift;
/// - croce direzionale: frecce.
class GamepadMapper {
  static const double deadZone = 0.15;

  /// Codici KEYCODE_BUTTON_* / KEYCODE_DPAD_* di Android.
  static int mouseButtonForButton(int androidKeyCode) {
    switch (androidKeyCode) {
      case 96: // KEYCODE_BUTTON_A
        return 1; // mouseLeft
      case 97: // KEYCODE_BUTTON_B
        return 2; // mouseRight
      default:
        return 0;
    }
  }

  static int virtualKeyForButton(int androidKeyCode) {
    switch (androidKeyCode) {
      case 99: // KEYCODE_BUTTON_X
        return 0x20; // VK_SPACE
      case 100: // KEYCODE_BUTTON_Y
        return 0x1B; // VK_ESCAPE
      case 102: // KEYCODE_BUTTON_L1
        return 0x11; // VK_CONTROL
      case 103: // KEYCODE_BUTTON_R1
        return 0x10; // VK_SHIFT
      case 108: // KEYCODE_BUTTON_START
        return 0x0D; // VK_RETURN
      case 109: // KEYCODE_BUTTON_SELECT
        return 0x09; // VK_TAB
      case 19: // KEYCODE_DPAD_UP
        return 0x26; // VK_UP
      case 20: // KEYCODE_DPAD_DOWN
        return 0x28; // VK_DOWN
      case 21: // KEYCODE_DPAD_LEFT
        return 0x25; // VK_LEFT
      case 22: // KEYCODE_DPAD_RIGHT
        return 0x27; // VK_RIGHT
      default:
        return 0;
    }
  }

  /// Azzera i valori piccoli della levetta per evitare movimenti involontari.
  static double applyDeadZone(double value) {
    if (value.abs() < deadZone) return 0.0;
    return value.clamp(-1.0, 1.0).toDouble();
  }
}
