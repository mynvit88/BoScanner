import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../imaging/processor.dart';
import '../imaging/quad.dart';
import 'common.dart';
import 'quad_painter.dart';

/// Lets the user adjust the page corners. Pops with the chosen [Quad].
class CropScreen extends StatefulWidget {
  const CropScreen({super.key, required this.imagePath, required this.initial});
  final String imagePath;
  final Quad initial;
  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  static const _margin = 28.0;

  late Quad _quad = widget.initial.area > .98 ? Quad.inset : widget.initial;
  late final ImageProvider _provider = ResizeImage(
    FileImage(File(widget.imagePath)),
    width: 1600,
    policy: ResizeImagePolicy.fit,
    height: 1600,
  );
  ui.Image? _image;
  ImageStream? _stream;
  late final _listener = ImageStreamListener(
    (info, _) => setState(() => _image = info.image),
    onError: (_, _) => showMessage(context, 'Không mở được ảnh'),
  );
  int? _grabbed; // 0-3 corners, 4-7 edges
  Offset? _finger;
  bool _detecting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stream != null) return;
    _stream = _provider.resolve(createLocalImageConfiguration(context))
      ..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  void _grab(Offset pos, Size size) {
    final pts = _quad.scale(size.width, size.height).points;
    final all = [...pts, for (var i = 0; i < 4; i++) (pts[i] + pts[(i + 1) % 4]) / 2];
    int? best;
    var distance = 44.0;
    for (var i = 0; i < 8; i++) {
      final d = (all[i] - pos).distance;
      if (d < distance) {
        best = i;
        distance = d;
      }
    }
    setState(() {
      _grabbed = best;
      _finger = pos;
    });
  }

  void _drag(Offset delta, Offset pos, Size size) {
    final g = _grabbed;
    if (g == null) return;
    final d = Offset(delta.dx / size.width, delta.dy / size.height);
    var q = _quad;
    for (final i in g < 4 ? [g] : [g - 4, (g - 3) % 4]) {
      final p = q.points[i] + d;
      q = q.withPoint(i, Offset(p.dx.clamp(0, 1), p.dy.clamp(0, 1)));
    }
    setState(() {
      _finger = pos;
      if (q.isConvex && q.area > .005) _quad = q;
    });
  }

  Future<void> _detect() async {
    setState(() => _detecting = true);
    Quad? found;
    try {
      found = await detectInFile(widget.imagePath);
    } catch (e) {
      debugPrint('Detection failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _detecting = false;
      if (found != null) _quad = found;
    });
    if (found == null) {
      showMessage(context, 'Không tìm thấy viền giấy, hãy kéo các góc bằng tay');
    }
  }

  @override
  Widget build(BuildContext context) {
    final img = _image;
    final accent = Theme.of(context).colorScheme.primaryFixedDim;
    return Scaffold(
      backgroundColor: const Color(0xFF111414),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: const Text('Cắt trang'),
      ),
      body: img == null
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, box) {
                final fit = applyBoxFit(
                  BoxFit.contain,
                  Size(img.width.toDouble(), img.height.toDouble()),
                  Size(
                    math.max(1, box.maxWidth - _margin * 2),
                    math.max(1, box.maxHeight - _margin * 2),
                  ),
                ).destination;
                Offset local(Offset p) => p - const Offset(_margin, _margin);
                return Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanDown: (e) => _grab(local(e.localPosition), fit),
                    onPanUpdate: (e) => _drag(e.delta, local(e.localPosition), fit),
                    onPanEnd: (_) => setState(() => _grabbed = null),
                    onPanCancel: () => setState(() => _grabbed = null),
                    child: Padding(
                      padding: const EdgeInsets.all(_margin),
                      child: SizedBox.fromSize(
                        size: fit,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fill(
                              child: RawImage(image: img, fit: BoxFit.fill),
                            ),
                            Positioned.fill(
                              child: CustomPaint(
                                painter: QuadPainter(
                                  _quad,
                                  color: accent,
                                  dim: true,
                                  handles: true,
                                ),
                              ),
                            ),
                            if (_grabbed != null && _grabbed! < 4)
                              _loupe(img, fit, accent),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              _tool(Icons.auto_fix_high, 'Tự động cắt', _detecting ? null : _detect),
              _tool(Icons.crop_free, 'Toàn ảnh', () => setState(() => _quad = Quad.full)),
              const Spacer(),
              FilledButton.icon(
                onPressed: img == null ? null : () => Navigator.pop(context, _quad),
                icon: const Icon(Icons.check),
                label: const Text('Tiếp tục'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tool(IconData icon, String label, VoidCallback? onTap) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 8),
    ),
    onPressed: onTap,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    ),
  );

  /// Magnifier in the opposite corner, since the finger hides the paper edge.
  Widget _loupe(ui.Image img, Size fit, Color accent) {
    const side = 116.0;
    final left = _finger!.dx > fit.width / 2;
    return Positioned(
      top: 0,
      left: left ? 0 : null,
      right: left ? null : 0,
      child: IgnorePointer(
        child: Container(
          width: side,
          height: side,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: ClipOval(
            child: CustomPaint(
              painter: _LoupePainter(img, _quad, _grabbed!, fit, accent),
            ),
          ),
        ),
      ),
    );
  }
}

class _LoupePainter extends CustomPainter {
  const _LoupePainter(this.image, this.quad, this.corner, this.shown, this.color);
  final ui.Image image;
  final Quad quad;
  final int corner;
  final Size shown;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const zoom = 2.5;
    final big = shown * zoom;
    final pts = quad.scale(big.width, big.height).points;
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = Colors.black)
      ..translate(size.width / 2 - pts[corner].dx, size.height / 2 - pts[corner].dy)
      ..drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Offset.zero & big,
        Paint()..filterQuality = FilterQuality.medium,
      )
      ..drawPath(
        Path()..addPolygon(pts, true),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
  }

  @override
  bool shouldRepaint(_LoupePainter old) => true;
}
