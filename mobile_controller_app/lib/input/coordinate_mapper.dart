import 'dart:ui';

/// Calcola con precisione il rettangolo video letterboxed/pillarboxed dentro il viewport
/// e converte le coordinate locali touch/trackpad nei valori normalizzati `0..65535`
/// richiesti dal protocollo `InputEvent` (0x21).
class RemoteCoordinateMapper {
  /// Restituisce il rettangolo effettivo occupato dal flusso video (aspect-fit)
  /// all'interno di un contenitore di dimensioni [containerSize].
  static Rect computeVideoRect({
    required Size containerSize,
    required int videoWidth,
    required int videoHeight,
  }) {
    if (containerSize.width <= 0 || containerSize.height <= 0) {
      return Rect.zero;
    }
    if (videoWidth <= 0 || videoHeight <= 0) {
      return Offset.zero & containerSize;
    }

    final videoAspect = videoWidth / videoHeight;
    final containerAspect = containerSize.width / containerSize.height;

    double renderW;
    double renderH;
    if (containerAspect > videoAspect) {
      // Barre nere laterali (pillarbox)
      renderH = containerSize.height;
      renderW = renderH * videoAspect;
    } else {
      // Barre nere sopra/sotto (letterbox)
      renderW = containerSize.width;
      renderH = renderW / videoAspect;
    }

    final left = (containerSize.width - renderW) / 2.0;
    final top = (containerSize.height - renderH) / 2.0;
    return Rect.fromLTWH(left, top, renderW, renderH);
  }

  /// Converte un punto locale [localPosition] nel contenitore touch
  /// nelle coordinate normalizzate `(xNorm, yNorm)` in `0..65535`.
  static ({int xNorm, int yNorm}) mapTouchToNormalized({
    required Offset localPosition,
    required Size containerSize,
    required int videoWidth,
    required int videoHeight,
  }) {
    final rect = computeVideoRect(
      containerSize: containerSize,
      videoWidth: videoWidth,
      videoHeight: videoHeight,
    );
    if (rect.width <= 0 || rect.height <= 0) {
      return (xNorm: 0, yNorm: 0);
    }

    final nx = ((localPosition.dx - rect.left) / rect.width).clamp(0.0, 1.0);
    final ny = ((localPosition.dy - rect.top) / rect.height).clamp(0.0, 1.0);

    return (
      xNorm: (nx * 65535.0).round().clamp(0, 65535),
      yNorm: (ny * 65535.0).round().clamp(0, 65535),
    );
  }

  /// Applica uno spostamento relativo in modalità Trackpad alle coordinate normalizzate correnti.
  static ({int xNorm, int yNorm}) applyTrackpadDelta({
    required int currentXNorm,
    required int currentYNorm,
    required Offset deltaPixels,
    required Size trackpadSize,
    double sensitivity = 1.6,
  }) {
    final denomW = trackpadSize.width > 1 ? trackpadSize.width : 400.0;
    final denomH = trackpadSize.height > 1 ? trackpadSize.height : 225.0;

    final dxNorm = (deltaPixels.dx / denomW) * 65535.0 * sensitivity;
    final dyNorm = (deltaPixels.dy / denomH) * 65535.0 * sensitivity;

    return (
      xNorm: (currentXNorm + dxNorm).round().clamp(0, 65535),
      yNorm: (currentYNorm + dyNorm).round().clamp(0, 65535),
    );
  }
}
