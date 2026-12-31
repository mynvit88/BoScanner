import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dartcv4/dartcv.dart' as cv;

const _size = 1000;
const _maxPoints = 60000;

/// Three short lines of text reach 7, drawings and photos stay below 3.
const _clear = 4.0;

/// Steepest slant looked for, in degrees.
const _range = 15.0;

/// Slant of the text lines and rules in [page], in degrees, positive when they
/// fall to the right. Zero when there is nothing clear to go by.
///
/// Seen along the lines, ink gathers in narrow bands with empty gaps between
/// them; the angle at which these stand out most is the slant. Text running
/// from top to bottom works too, as on a page photographed sideways.
double measureSkew(cv.Mat page) {
  final k = math.min(1.0, _size / math.max(page.cols, page.rows));
  final w = math.max(1, (page.cols * k).round());
  final h = math.max(1, (page.rows * k).round());
  if (w < 60 || h < 60) return 0;
  final small = cv.resize(page, (w, h), interpolation: cv.INTER_AREA);
  final gray = small.channels == 1 ? small : cv.cvtColor(small, cv.COLOR_BGR2GRAY);
  final ink = Uint8List.fromList(
    cv
        .adaptiveThreshold(
          cv.gaussianBlur(gray, (3, 3), 0),
          255,
          cv.ADAPTIVE_THRESH_MEAN_C,
          cv.THRESH_BINARY_INV,
          25,
          12,
        )
        .data,
  );

  // Remains of the desk at the rim would pull towards the paper edge.
  final mx = (w * .03).round(), my = (h * .03).round();
  final at = <int>[];
  for (var y = my; y < h - my; y++) {
    for (var x = mx; x < w - mx; x++) {
      if (ink[y * w + x] != 0) at.add(y * w + x);
    }
  }
  if (at.length < 400) return 0;
  final step = math.max(1.0, at.length / _maxPoints);
  final n = (at.length / step).floor();
  final xs = Float64List(n), ys = Float64List(n);
  for (var i = 0; i < n; i++) {
    final v = at[(i * step).floor()];
    xs[i] = v % w - w / 2;
    ys[i] = v ~/ w - h / 2;
  }

  final across = _search(xs, ys, w, h);
  // Turned a quarter, lines running down the page run across it.
  final down = _search(ys, Float64List.fromList([for (final x in xs) -x]), h, w);
  final best = across.clarity >= down.clarity ? across : down;
  return best.clarity < _clear || best.angle.abs() < .1 ? 0 : best.angle;
}

typedef _Slant = ({double angle, double clarity});

_Slant _search(Float64List xs, Float64List ys, int w, int h) {
  final bins = Float64List((math.sqrt(w * w + h * h)).ceil() + 8);
  double score(double degrees) => _banding(xs, ys, degrees, bins);

  var best = 0.0, top = -1.0;
  final all = <double>[];
  for (var a = -_range; a <= _range; a += .25) {
    final s = score(a);
    all.add(s);
    if (s > top) {
      top = s;
      best = a;
    }
  }
  all.sort();
  // At the end of the range the true peak may lie beyond it.
  if (best.abs() > _range - .5) return (angle: 0, clarity: 0);
  final middle = best;
  for (var a = middle - .3; a <= middle + .3; a += .03) {
    final s = score(a);
    if (s > top) {
      top = s;
      best = a;
    }
  }
  final typical = all[all.length ~/ 2];
  return (angle: best, clarity: typical <= 0 ? 0 : top / typical);
}

/// How strongly the ink is banded along lines of the given slant.
double _banding(Float64List xs, Float64List ys, double degrees, Float64List bins) {
  bins.fillRange(0, bins.length, 0);
  final s = math.sin(degrees * math.pi / 180), c = math.cos(degrees * math.pi / 180);
  final middle = bins.length / 2;
  for (var i = 0; i < xs.length; i++) {
    final v = ys[i] * c - xs[i] * s + middle;
    final b = v.floor(), f = v - b;
    bins[b] += 1 - f;
    bins[b + 1] += f;
  }
  // Differences over two pixels, so that zero, where points fall exactly on the
  // bins, gets no advantage.
  var sum = 0.0;
  for (var i = 3; i < bins.length; i++) {
    final d = bins[i] + bins[i - 1] - bins[i - 2] - bins[i - 3];
    sum += d * d;
  }
  return sum;
}

/// Turns [page] back by [degrees]. The paper is continued into the corners this
/// uncovers. For small angles the size stays; only slivers of margin are lost.
cv.Mat straighten(cv.Mat page, double degrees) {
  if (degrees == 0) return page;
  final w = page.cols, h = page.rows;
  final m = cv.getRotationMatrix2D(cv.Point2f(w / 2, h / 2), degrees, 1);
  var width = w, height = h;
  if (degrees.abs() > 3) {
    final s = math.sin(degrees * math.pi / 180).abs();
    final c = math.cos(degrees * math.pi / 180);
    width = (w * c + h * s).round();
    height = (w * s + h * c).round();
    m.set<double>(0, 2, m.at<double>(0, 2) + (width - w) / 2);
    m.set<double>(1, 2, m.at<double>(1, 2) + (height - h) / 2);
  }
  return cv.warpAffine(
    page,
    m,
    (width, height),
    flags: cv.INTER_CUBIC,
    borderMode: cv.BORDER_REPLICATE,
  );
}
