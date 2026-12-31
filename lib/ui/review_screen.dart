import 'dart:io';

import 'package:flutter/material.dart';

import '../imaging/processor.dart';
import '../imaging/quad.dart';
import 'quad_painter.dart';

/// Shows an automatic shot with the page found in it. Pops with true to keep
/// it; anything else means shooting again.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key, required this.imagePath, this.detect = detectInFile});
  final String imagePath;
  final Future<Quad?> Function(String path) detect;
  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  Quad? _quad;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _detect();
  }

  Future<void> _detect() async {
    Quad? found;
    try {
      found = await widget.detect(widget.imagePath);
    } catch (e) {
      debugPrint('Detection failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _quad = found;
      _done = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primaryFixedDim;
    return Scaffold(
      backgroundColor: const Color(0xFF111414),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        automaticallyImplyLeading: false,
        title: const Text('Xem lại ảnh'),
      ),
      body: Column(
        children: [
          Expanded(
            child: InteractiveViewer(
              maxScale: 5,
              child: Center(
                child: Stack(
                  children: [
                    Image.file(
                      File(widget.imagePath),
                      cacheWidth: 1600,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Text(
                        'Không mở được ảnh',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                    if (_quad != null)
                      Positioned.fill(
                        child: CustomPaint(
                          painter: QuadPainter(_quad!, color: accent, dim: true),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              !_done
                  ? 'Đang nhận diện trang…'
                  : _quad == null
                  ? 'Không tìm thấy viền trang trong ảnh này'
                  : 'Chỉ phần trong khung được giữ lại',
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: () => Navigator.pop(context, false),
                  icon: const Icon(Icons.replay),
                  label: const Text('Chụp lại'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(Icons.check),
                  label: const Text('Dùng ảnh này'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
