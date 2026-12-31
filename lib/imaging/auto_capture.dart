import 'dart:math' as math;
import 'dart:ui';

import 'quad.dart';

/// What one live camera frame says about the shot it would make.
class FrameReading {
  const FrameReading({required this.quad, required this.sharpness, required this.light});

  /// The page, normalised to the frame, or null when none was found.
  final Quad? quad;

  /// Focus measure. Only comparable between frames of the same scene.
  final double sharpness;

  /// Mean brightness, 0..255.
  final double light;
}

enum CaptureAdvice {
  searching('Đang tìm trang văn bản…'),
  nextPage('Chuyển sang trang tiếp theo'),
  dark('Thiếu sáng, hãy bật đèn'),
  cutOff('Đưa trọn trang vào khung hình'),
  closer('Đưa máy lại gần hơn'),
  tilted('Giữ máy song song với trang'),
  steady('Giữ yên máy…'),
  shoot('Đang chụp…');

  const CaptureAdvice(this.label);
  final String label;
}

/// Decides when a live view is good enough to take the picture by itself: the
/// whole page is visible, large and seen straight on, and the phone has been
/// still long enough for the focus to reach its best.
class AutoCapture {
  static const _hold = Duration(milliseconds: 900);

  /// Focus noise must not block the shot forever.
  static const _patience = Duration(milliseconds: 2500);
  static const _pause = Duration(seconds: 2);
  static const _minFrames = 4;

  Quad? _anchor;
  Duration _since = Duration.zero;
  int _frames = 0, _misses = 0;
  double _sharpest = 0;

  bool _waiting = false;
  Quad? _taken;
  Duration? _waitingSince;

  /// How far the current steady view is towards a shot, 0..1.
  double get progress => _progress;
  double _progress = 0;

  /// Starts over, ready to shoot whatever is in view.
  void reset() {
    _restart();
    _waiting = false;
    _taken = null;
    _waitingSince = null;
    _misses = 0;
  }

  /// Holds back until the page just taken has left the view, so that it is not
  /// taken twice.
  void waitForNextPage() {
    reset();
    _waiting = true;
  }

  void _restart() {
    _anchor = null;
    _frames = 0;
    _sharpest = 0;
    _progress = 0;
  }

  /// Judges the frame seen at [now], a monotonic time. [frame] is the size of
  /// the upright frame and [minArea] the share of it the page has to fill.
  CaptureAdvice add(
    FrameReading r, {
    required Duration now,
    required Size frame,
    double minArea = .2,
  }) {
    final q = r.quad;
    _misses = q == null ? _misses + 1 : 0;

    if (_waiting) {
      final since = _waitingSince ??= now;
      // Compared with the first view after the shot, because the phone moves
      // while the user is confirming it.
      _taken ??= q;
      final changed = _misses >= 3 || (q != null && q.distanceTo(_taken!) > .08);
      if (!changed || now - since < _pause) return CaptureAdvice.nextPage;
      _waiting = false;
    }

    if (q == null) {
      // Detection drops single frames even when nothing moves.
      if (_misses < 2 && _anchor != null) return CaptureAdvice.steady;
      _restart();
      return r.light < 45 ? CaptureAdvice.dark : CaptureAdvice.searching;
    }
    final problem = _problem(q, r, frame, minArea);
    if (problem != null) {
      _restart();
      return problem;
    }

    if (_anchor == null || q.distanceTo(_anchor!) > .02) {
      _restart();
      _anchor = q;
      _since = now;
    }
    _frames++;
    _sharpest = math.max(_sharpest, r.sharpness);
    final held = now - _since;
    _progress = math.min(1, held.inMilliseconds / _hold.inMilliseconds);
    if (held < _hold || _frames < _minFrames) return CaptureAdvice.steady;
    if (r.sharpness < _sharpest * .85 && held < _patience) return CaptureAdvice.steady;
    _restart();
    return CaptureAdvice.shoot;
  }

  static CaptureAdvice? _problem(Quad q, FrameReading r, Size frame, double minArea) {
    if (r.light < 45) return CaptureAdvice.dark;
    if (q.points.any((p) => p.dx < .015 || p.dx > .985 || p.dy < .015 || p.dy > .985)) {
      return CaptureAdvice.cutOff;
    }
    if (q.area < minArea) return CaptureAdvice.closer;
    if (!q.scale(frame.width, frame.height).isFrontal) return CaptureAdvice.tilted;
    return null;
  }
}
