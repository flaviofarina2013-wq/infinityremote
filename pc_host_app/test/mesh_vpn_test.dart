import 'package:flutter_test/flutter_test.dart';
import 'package:pc_host_app/services/host_session_controller.dart';

void main() {
  test('riconosce gli indirizzi delle VPN mesh (Tailscale 100.64.0.0/10)', () {
    expect(HostSessionController.isMeshVpnAddress('100.64.0.1'), isTrue);
    expect(HostSessionController.isMeshVpnAddress('100.101.102.103'), isTrue);
    expect(HostSessionController.isMeshVpnAddress('100.127.255.254'), isTrue);

    // Fuori dall'intervallo 100.64-127.
    expect(HostSessionController.isMeshVpnAddress('100.63.0.1'), isFalse);
    expect(HostSessionController.isMeshVpnAddress('100.128.0.1'), isFalse);
    // Indirizzi LAN normali.
    expect(HostSessionController.isMeshVpnAddress('192.168.1.50'), isFalse);
    expect(HostSessionController.isMeshVpnAddress('10.0.2.16'), isFalse);
    expect(HostSessionController.isMeshVpnAddress('127.0.0.1'), isFalse);
    expect(HostSessionController.isMeshVpnAddress(''), isFalse);
  });
}
