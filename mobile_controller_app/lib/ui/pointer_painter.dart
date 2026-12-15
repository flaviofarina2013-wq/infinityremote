import 'package:flutter/material.dart';

/// Forme del puntatore disegnato sopra il video.
enum PointerStyle { arrow, dot }

/// Disegna il puntatore del PC sul telefono, con dimensione e colore scelti
/// dall'utente. Il bordo è sempre del colore opposto per restare visibile su
/// qualsiasi sfondo. [pulse] va da 0 a 1 e disegna l'onda del click.
class PointerPainter extends CustomPainter {
  final Color color;
  final PointerStyle style;
  final double pulse;

  const PointerPainter({
    required this.color,
    required this.style,
    this.pulse = 0,
  });

  static Size baseSize(PointerStyle style) =>
      style == PointerStyle.dot ? const Size(22, 22) : const Size(18, 24);

  Color get _outline =>
      color.computeLuminance() > 0.55 ? Colors.black : Colors.white;

  @override
  void paint(Canvas canvas, Size size) {
    if (pulse > 0 && pulse < 1) {
      final center = style == PointerStyle.dot
          ? Offset(size.width / 2, size.height / 2)
          : Offset(size.width * 0.12, size.height * 0.08);
      final ring = Paint()
        ..color = color.withValues(alpha: (1 - pulse) * 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;
      canvas.drawCircle(center, size.width * (0.5 + pulse * 1.1), ring);
    }

    if (style == PointerStyle.dot) {
      final center = Offset(size.width / 2, size.height / 2);
      final radius = size.width / 2 - 1.5;
      final outline = Paint()
        ..color = _outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2;
      final fill = Paint()..color = color;
      canvas.drawCircle(center, radius, fill..style = PaintingStyle.fill);
      canvas.drawCircle(center, radius, outline);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = color.withValues(alpha: 0.25)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      canvas.drawCircle(
        center,
        radius * 0.28,
        Paint()..color = _outline.withValues(alpha: 0.9),
      );
      return;
    }

    final path = Path()
      ..moveTo(0.5, 0.5)
      ..lineTo(0.5, 19.0)
      ..lineTo(5.0, 14.5)
      ..lineTo(8.0, 21.5)
      ..lineTo(11.0, 20.0)
      ..lineTo(8.0, 13.0)
      ..lineTo(13.5, 13.0)
      ..close();

    canvas.save();
    canvas.scale(size.width / 18.0, size.height / 24.0);
    canvas.drawPath(
      path,
      Paint()
        ..color = _outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(path, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PointerPainter old) =>
      old.color != color || old.style != style || old.pulse != pulse;
}
