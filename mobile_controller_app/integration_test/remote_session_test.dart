import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mobile_controller_app/services/controller_session_service.dart';

/// Verifica su dispositivo/emulatore reale che l'app telefono:
/// 1. si registri sul server Rendez-Vous;
/// 2. apra una sessione verso il PC Host (P2P o relay);
/// 3. riceva e decodifichi i frame video.
///
/// Avvio (PC host e server già attivi):
///   flutter test integration_test/remote_session_test.dart -d `device`
///     --dart-define=SERVER_IP=10.0.2.2 --dart-define=HOST_ID=123456789
/// Con `SERVER_IP=auto` si forza il percorso di auto-discovery in broadcast.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const serverIp = String.fromEnvironment(
    'SERVER_IP',
    defaultValue: '10.0.2.2',
  );
  const hostId = int.fromEnvironment('HOST_ID', defaultValue: 123456789);

  testWidgets(
    'registrazione + connessione + video dal PC Host',
    (tester) async {
      final service = ControllerSessionService();
      await service.initialize();

      // SERVER_IP=auto forza il percorso di auto-discovery in broadcast.
      final target = serverIp == 'auto' ? '127.0.0.1' : serverIp;
      final registered = await service.registerWithRendezVous(
        host: target,
        port: 21116,
      );
      expect(
        registered,
        isTrue,
        reason: 'registrazione fallita: ${service.statusError}',
      );
      expect(service.myDeviceId, isNotNull);

      await service.connectToHost(
        hostId: hostId,
        password: '',
        preferredCodec: 1,
      );

      final deadline = DateTime.now().add(const Duration(seconds: 25));
      while (DateTime.now().isBefore(deadline) && !service.isSessionConnected) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }

      expect(
        service.isSessionConnected,
        isTrue,
        reason:
            'sessione non stabilita: ${service.statusError ?? service.logs.take(6).join(' | ')}',
      );

      final videoDeadline = DateTime.now().add(const Duration(seconds: 20));
      while (DateTime.now().isBefore(videoDeadline) &&
          service.videoDecoder.decodedFrames == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }

      // ignore: avoid_print
      print(
        '[IT] connected=${service.connectionState} '
        'frames=${service.videoDecoder.decodedFrames} '
        'size=${service.videoDecoder.videoWidth}x${service.videoDecoder.videoHeight} '
        'fps=${service.liveFps} err=${service.statusError}',
      );
      expect(
        service.videoDecoder.decodedFrames,
        greaterThan(0),
        reason: 'nessun frame video decodificato',
      );

      service.dispose();
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
