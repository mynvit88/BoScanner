import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../imaging/auto_capture.dart';
import '../imaging/processor.dart';
import '../imaging/quad.dart';
import 'common.dart';
import 'quad_painter.dart';
import 'review_screen.dart';
import 'scan_flow.dart';

class CaptureResult {
  const CaptureResult(this.mode, this.paths, {this.reviewed = false});
  final ScanMode mode;
  final List<String> paths;

  /// True when the last shot was automatic and accepted by the user.
  final bool reviewed;
}

/// Camera with a live page outline. Pops with a [CaptureResult].
class CameraScreen extends StatefulWidget {
  const CameraScreen({
    super.key,
    this.initialMode = ScanMode.single,
    this.autoCapture = false,
    this.onAutoCapture,
  });
  final ScanMode initialMode;
  final bool autoCapture;

  /// Called when the user switches automatic capture on or off.
  final ValueChanged<bool>? onAutoCapture;
  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> with WidgetsBindingObserver {
  late ScanMode _mode = widget.initialMode;
  final _shots = <String>[];
  CameraController? _camera;
  String? _error;
  Quad? _live;
  int _misses = 0;
  bool _analysing = false, _shooting = false, _torch = false, _handedOver = false;
  bool _opening = false;
  DateTime _nextFrame = DateTime(0);

  late bool _auto = widget.autoCapture;
  final _capture = AutoCapture();
  final _clock = Stopwatch()..start();
  CaptureAdvice _advice = CaptureAdvice.searching;
  bool _streamFailed = false;
  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _open();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SystemChrome.setPreferredOrientations([]);
    _camera?.dispose();
    if (!_handedOver) _deleteShots();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The system takes the camera away from background apps.
    if (state == AppLifecycleState.paused) {
      final c = _camera;
      setState(() {
        _camera = null;
        _live = null;
        _torch = false;
        _capture.reset();
      });
      c?.dispose();
    } else if (state == AppLifecycleState.resumed && _camera == null) {
      _open();
    }
  }

  Future<void> _open() async {
    if (_opening) return;
    _opening = true;
    setState(() => _error = null);
    CameraController? c;
    try {
      final all = await availableCameras();
      if (all.isEmpty) throw CameraException('none', null);
      c = CameraController(
        all.firstWhere(
          (x) => x.lensDirection == CameraLensDirection.back,
          orElse: () => all.first,
        ),
        ResolutionPreset.max,
        enableAudio: false,
        imageFormatGroup: Platform.isIOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.yuv420,
      );
      await c.initialize();
      await c.setFlashMode(FlashMode.off).catchError((_) {});
      if (!mounted) return await c.dispose();
      setState(() => _camera = c);
      await _startStream(c);
    } on CameraException catch (e) {
      await c?.dispose();
      if (!mounted) return;
      setState(() {
        _camera = null;
        _error = switch (e.code) {
          'none' => 'Thiết bị này không có camera.',
          'CameraAccessDenied' ||
          'CameraAccessDeniedWithoutPrompt' ||
          'CameraAccessRestricted' =>
            'BoScanner chưa được phép dùng camera. Hãy bật quyền Camera trong Cài đặt.',
          _ => 'Không mở được camera.',
        };
      });
    } finally {
      _opening = false;
    }
  }

  /// The outline is a convenience: without a stream, pages are still detected
  /// after the shot.
  Future<void> _startStream(CameraController c) async {
    try {
      await c.startImageStream((f) => _onFrame(c, f));
      if (mounted && _streamFailed) setState(() => _streamFailed = false);
    } catch (e) {
      debugPrint('No live detection: $e');
      if (mounted && _camera == c) setState(() => _streamFailed = true);
    }
  }

  Future<void> _onFrame(CameraController c, CameraImage f) async {
    final now = DateTime.now();
    if (_analysing || _shooting || now.isBefore(_nextFrame)) return;
    _analysing = true;
    _nextFrame = now.add(const Duration(milliseconds: 160));
    try {
      final plane = f.planes.first;
      final reading = await readFrame(
        plane.bytes,
        width: f.width,
        height: f.height,
        rowStride: plane.bytesPerRow,
        bytesPerPixel: Platform.isIOS ? 4 : (plane.bytesPerPixel ?? 1),
      );
      // Android delivers frames in sensor orientation.
      final turns = f.width > f.height ? c.description.sensorOrientation ~/ 90 : 0;
      final q = reading.quad?.rotated(turns);
      if (!mounted || _camera != c || _shooting) return;
      // Ride out a few misses so the outline does not flicker.
      _misses = q == null ? _misses + 1 : 0;
      if (q != null || _misses > 3) setState(() => _live = q);
      if (!_auto) return;
      // Nothing may be shot behind a dialog or while the screen is closing.
      if (_route?.isCurrent == false) return _capture.reset();
      final (w, h) = (f.width.toDouble(), f.height.toDouble());
      final advice = _capture.add(
        FrameReading(quad: q, sharpness: reading.sharpness, light: reading.light),
        now: _clock.elapsed,
        frame: turns.isOdd ? Size(h, w) : Size(w, h),
        minArea: _mode == ScanMode.idCard ? .1 : .2,
      );
      setState(() => _advice = advice);
      if (advice == CaptureAdvice.shoot) unawaited(_shoot(auto: true));
    } catch (e) {
      debugPrint('Frame skipped: $e');
    } finally {
      _analysing = false;
    }
  }

  /// Automatic shots are shown for approval before they count.
  Future<void> _shoot({bool auto = false}) async {
    final c = _camera;
    if (c == null || _shooting) return;
    setState(() => _shooting = true);
    HapticFeedback.mediumImpact();
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
      final shot = await c.takePicture();
      // Closed, or asked to close, while the picture was being taken.
      final closed = !mounted || _route?.isActive == false;
      if (!mounted || closed || (auto && _route?.isCurrent == false)) {
        File(shot.path).delete().ignore();
        _capture.reset();
        if (!closed && _camera == c) await _startStream(c);
        return;
      }
      if (auto) {
        final keep = await Navigator.of(context).push<bool>(
          MaterialPageRoute(builder: (_) => ReviewScreen(imagePath: shot.path)),
        );
        if (keep != true || !mounted) {
          File(shot.path).delete().ignore();
          _capture.reset();
          // The camera is replaced when the app was in the background.
          if (mounted && _camera == c) await _startStream(c);
          return;
        }
      }
      _shots.add(shot.path);
      _capture.waitForNextPage();
      if (_mode == ScanMode.single || (_mode == ScanMode.idCard && _shots.length == 2)) {
        return _finish(reviewed: auto);
      }
      if (_camera == c) await _startStream(c);
    } on CameraException catch (e) {
      debugPrint('Capture failed: $e');
      _capture.reset();
      if (mounted) showMessage(context, 'Chụp không thành công, hãy thử lại');
      if (_camera == c) await _startStream(c);
    } finally {
      if (mounted) setState(() => _shooting = false);
    }
  }

  void _finish({bool reviewed = false}) {
    _handedOver = true;
    Navigator.pop(context, CaptureResult(_mode, List.of(_shots), reviewed: reviewed));
  }

  void _deleteShots() {
    for (final s in _shots) {
      File(s).delete().ignore();
    }
    _shots.clear();
  }

  Future<void> _close() async {
    if (_shots.isNotEmpty &&
        !await confirm(
          context,
          title: 'Bỏ các ảnh đã chụp?',
          message: '${_shots.length} ảnh chưa lưu sẽ bị xóa.',
          action: 'Bỏ',
        )) {
      return;
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _toggleTorch() async {
    try {
      await _camera?.setFlashMode(_torch ? FlashMode.off : FlashMode.torch);
      if (mounted) setState(() => _torch = !_torch);
    } on CameraException {
      if (mounted) showMessage(context, 'Thiết bị không có đèn flash');
    }
  }

  void _setAuto(bool value) {
    setState(() {
      _auto = value;
      _advice = CaptureAdvice.searching;
      // Shots already taken may still be in view.
      _shots.isEmpty ? _capture.reset() : _capture.waitForNextPage();
    });
    widget.onAutoCapture?.call(value);
  }

  String get _autoHint {
    if (!_auto) return 'Máy tự chụp khi trang rõ nét và thẳng góc';
    if (_streamFailed) return 'Máy này không hỗ trợ, hãy bấm nút chụp';
    if (_shooting) return CaptureAdvice.shoot.label;
    if (_advice == CaptureAdvice.nextPage && _mode == ScanMode.idCard) {
      return 'Lật thẻ sang mặt sau';
    }
    return _advice.label;
  }

  String get _hint => switch (_mode) {
    ScanMode.single => 'Đặt tài liệu gọn trong khung hình',
    ScanMode.multi => 'Chụp lần lượt từng trang rồi bấm Xong',
    ScanMode.book => 'Mở sách, chụp cả hai trang cùng lúc',
    ScanMode.idCard => _shots.isEmpty ? 'Chụp mặt trước' : 'Lật thẻ, chụp mặt sau',
  };

  @override
  Widget build(BuildContext context) {
    final c = _camera;
    return PopScope(
      canPop: _shots.isEmpty || _handedOver,
      onPopInvokedWithResult: (done, _) {
        if (!done) _close();
      },
      child: Theme(
        data: ThemeData.from(
          colorScheme: ColorScheme.fromSeed(
            seedColor: Theme.of(context).colorScheme.primary,
            brightness: Brightness.dark,
          ),
        ),
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            leading: IconButton(
              tooltip: 'Đóng',
              icon: const Icon(Icons.close),
              onPressed: _close,
            ),
            title: Text(_hint, style: const TextStyle(fontSize: 15)),
            centerTitle: true,
            actions: [
              IconButton(
                tooltip: 'Đèn',
                icon: Icon(_torch ? Icons.flash_on : Icons.flash_off),
                onPressed: c == null ? null : _toggleTorch,
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(child: Center(child: _preview(c))),
              SwitchListTile(
                dense: true,
                secondary: const Icon(Icons.motion_photos_auto_outlined),
                title: const Text('Tự động chụp'),
                subtitle: Text(_autoHint, maxLines: 1, overflow: TextOverflow.ellipsis),
                value: _auto,
                onChanged: _shooting ? null : _setAuto,
              ),
              _modes(),
              _controls(c),
            ],
          ),
        ),
      ),
    );
  }

  Widget _preview(CameraController? c) {
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography_outlined, size: 48),
            const SizedBox(height: 16),
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: _open, child: const Text('Thử lại')),
          ],
        ),
      );
    }
    if (c == null) return const CircularProgressIndicator();
    return CameraPreview(
      c,
      child: CustomPaint(
        painter: _live == null
            ? null
            : QuadPainter(_live!, color: const Color(0xFF5FE3C8)),
        child: _mode == ScanMode.book
            ? const Center(child: VerticalDivider(color: Colors.white70, thickness: 1))
            : null,
      ),
    );
  }

  Widget _modes() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
    child: Row(
      children: [
        for (final m in ScanMode.values)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: ChoiceChip(
              label: Text(m.label),
              showCheckmark: false,
              selected: m == _mode,
              // Shots already taken belong to the current mode.
              onSelected: _shots.isNotEmpty || _shooting
                  ? null
                  : (_) => setState(() {
                      _mode = m;
                      _capture.reset();
                    }),
            ),
          ),
      ],
    ),
  );

  Widget _controls(CameraController? c) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 20),
      child: Row(
        children: [
          Expanded(
            child: Align(alignment: Alignment.centerLeft, child: _lastShot()),
          ),
          Semantics(
            button: true,
            label: 'Chụp',
            child: GestureDetector(
              onTap: c == null || _shooting ? null : _shoot,
              child: Stack(
                children: [
                  Container(
                    width: 74,
                    height: 74,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 3),
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: c == null || _shooting ? Colors.white38 : Colors.white,
                      ),
                    ),
                  ),
                  if (_auto && !_shooting && _capture.progress > 0)
                    Positioned.fill(
                      child: CircularProgressIndicator(
                        value: _capture.progress,
                        strokeWidth: 5,
                        color: const Color(0xFF5FE3C8),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: _shots.isEmpty
                  ? null
                  : FilledButton(
                      onPressed: _shooting ? null : _finish,
                      child: Text('Xong (${_shots.length})'),
                    ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget? _lastShot() => _shots.isEmpty
      ? null
      : Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.file(
                File(_shots.last),
                width: 44,
                height: 58,
                cacheWidth: 132,
                fit: BoxFit.cover,
              ),
            ),
            IconButton(
              tooltip: 'Bỏ ảnh vừa chụp',
              icon: const Icon(Icons.undo),
              onPressed: _shooting
                  ? null
                  : () => setState(() {
                      File(_shots.removeLast()).delete().ignore();
                      // The same page may now be taken again.
                      _capture.reset();
                    }),
            ),
          ],
        );
}
