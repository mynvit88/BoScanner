import 'package:flutter/material.dart';

import '../imaging/quad.dart';

/// Draws a page outline over a photo; [dim] darkens everything outside it.
class QuadPainter extends CustomPainter {
  const QuadPainter(
    this.quad, {
    required this.color,
    this.dim = false,
    this.handles = false,
  });

  final Quad quad;
  final Color color;
  final bool dim, handles;

  @override
  void paint(Canvas canvas, Size size) {
    final pts = quad.scale(size.width, size.height).points;
    final path = Path()..addPolygon(pts, true);
    if (dim) {
      canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addPath(path, Offset.zero),
        Paint()..color = Colors.black54,
      );
    } else {
      canvas.drawPath(path, Paint()..color = color.withValues(alpha: .18));
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2.5,
    );
    if (!handles) return;
    final fill = Paint()..color = Colors.white;
    final ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    for (var i = 0; i < 4; i++) {
      canvas
        ..drawCircle(pts[i], 11, fill)
        ..drawCircle(pts[i], 11, ring)
        ..drawCircle((pts[i] + pts[(i + 1) % 4]) / 2, 6, fill)
        ..drawCircle((pts[i] + pts[(i + 1) % 4]) / 2, 6, ring);
    }
  }

  @override
  bool shouldRepaint(QuadPainter old) =>
      old.quad != quad || old.color != color || old.dim != dim || old.handles != handles;
}
