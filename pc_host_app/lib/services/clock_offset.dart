/// Stima della differenza fra l'orologio del peer e quello locale.
///
/// Un messaggio che ha aspettato in coda fa sembrare il peer indietro: conta
/// quindi solo il campione arrivato più in fretta fra gli ultimi, non la media
/// (che all'avvio dava latenze negative per diversi secondi).
class ClockOffset {
  static const int _window = 20;
  final List<int> _samplesMs = [];
  int _us = 0;

  bool get known => _samplesMs.isNotEmpty;
  int get us => _us;

  void add({required int peerMs, required int localMs, required int minRttMs}) {
    _samplesMs.add(peerMs - localMs);
    if (_samplesMs.length > _window) _samplesMs.removeAt(0);
    final best = _samplesMs.reduce((a, b) => a > b ? a : b);
    _us = (best * 1000) + minRttMs * 500;
  }

  void reset() {
    _samplesMs.clear();
    _us = 0;
  }
}
