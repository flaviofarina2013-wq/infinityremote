import 'dart:io';

/// I buffer UDP di default (64 KB su Windows, ~200 KB su Android) sono troppo
/// piccoli per il video: un frame 1080p è formato da decine di datagrammi e pochi
/// frame consecutivi riempiono il buffer in pochi millisecondi. Quando è pieno
/// il kernel scarta i datagrammi *prima* che l'app possa leggerli: da lì
/// perdite, ritrasmissioni KCP e ritardo crescente.
///
/// Il buffer di ricezione resta grande (assorbe i burst dei keyframe), ma
/// quello di trasmissione è volutamente piccolo: una coda enorme nel kernel
/// trattiene i pacchetti e li consegna in ritardo quando la rete si sblocca.
const int udpBufferBytes = 4 << 20; // 4 MB (ricezione)
const int udpSendBufferBytes = 512 << 10; // 512 KB (trasmissione)

int get _soRecvBuf => Platform.isWindows ? 0x1002 : 8; // SO_RCVBUF
int get _soSendBuf => Platform.isWindows ? 0x1001 : 7; // SO_SNDBUF

void tuneUdpSocket(
  RawDatagramSocket socket, {
  int bytes = udpBufferBytes,
  int sendBytes = udpSendBufferBytes,
}) {
  try {
    socket.setRawOption(
      RawSocketOption.fromInt(RawSocketOption.levelSocket, _soRecvBuf, bytes),
    );
  } catch (_) {
    // Piattaforme che non permettono di modificare il buffer: si continua
    // con il default.
  }
  try {
    socket.setRawOption(
      RawSocketOption.fromInt(
        RawSocketOption.levelSocket,
        _soSendBuf,
        sendBytes,
      ),
    );
  } catch (_) {}
}
