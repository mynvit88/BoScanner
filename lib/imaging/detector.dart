import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:dartcv4/dartcv.dart' as cv;

import 'quad.dart';

const _workSize = 480;
const _refineSize = 1200;

/// Morphological closing. The binding treats everything outside the image as
/// black by default, which would draw a false frame around it.
cv.Mat closeGaps(cv.Mat m, cv.Mat kernel) =>
    cv.morphologyEx(m, cv.MORPH_CLOSE, kernel, borderType: cv.BORDER_REPLICATE);

/// Finds the sheet of paper in a BGR or grayscale image, or null when nothing
/// looks convincingly like a page. Quick enough for live frames.
Quad? detectPage(cv.Mat image) => _candidates(image).firstOrNull?.quad;

/// Like [detectPage] for stored colour photos: slower, but the sides are fitted
/// to the paper edge at a higher resolution, and frames printed on the paper,
/// such as tables, are not mistaken for a page.
Quad? findPage(cv.Mat image) {
  final candidates = _candidates(image, cutOff: true);
  if (candidates.isEmpty) return null;
  final k = math.min(1.0, _refineSize / math.max(image.cols, image.rows));
  final fine = cv.gaussianBlur(
    cv.resize(image, (
      (image.cols * k).round(),
      (image.rows * k).round(),
    ), interpolation: cv.INTER_AREA),
    (3, 3),
    0,
  );
  final photo = _Pixels(fine);
  final tried = <Quad>[];
  _Candidate? best;
  for (final c in candidates) {
    if (tried.any((q) => q.distanceTo(c.quad) < .02)) continue;
    if (tried.length == 8) break;
    tried.add(c.quad);
    final fitted = _fitToPaper(photo, c);
    if (fitted != null && (best == null || fitted.score > best.score)) best = fitted;
  }
  return best?.quad;
}

/// Looks for a better crop than [current]: in the whole photo when [wholePhoto]
/// is set, then for a page with some background left around it inside the
/// current crop, which [flatten] cuts out. Null when no page is found.
Quad? recropPage(
  cv.Mat image,
  Quad current,
  cv.Mat Function(cv.Mat, Quad) flatten, {
  bool wholePhoto = true,
}) {
  final outer = wholePhoto ? findPage(image) : null;
  // The photo may show several sheets; stay with the one already chosen.
  final same = outer != null && _overlap(outer, current);
  if (same && outer.distanceTo(current) > sameCrop) return outer;
  final inner = findPage(flatten(image, current));
  if (inner != null && inner.area > .4) {
    final p = [for (final o in inner.points) current.project(o.dx, o.dy)];
    return Quad(p[0], p[1], p[2], p[3]);
  }
  return same ? outer : null;
}

/// Crops closer than this look alike.
const sameCrop = .004;

bool _overlap(Quad a, Quad b) => _inside(a, _centre(b)) && _inside(b, _centre(a));

Offset _centre(Quad q) => q.project(.5, .5);

bool _inside(Quad q, Offset o) {
  final p = q.points;
  for (var i = 0; i < 4; i++) {
    final a = p[(i + 1) % 4] - p[i], b = o - p[i];
    if (a.dx * b.dy - a.dy * b.dx < 0) return false;
  }
  return true;
}

/// With [cutOff], pages that leave the photo on two sides are considered too.
List<_Candidate> _candidates(cv.Mat image, {bool cutOff = false}) {
  final k = _workSize / math.max(image.cols, image.rows);
  final w = math.max(1, (image.cols * k).round());
  final h = math.max(1, (image.rows * k).round());
  final small = cv.resize(image, (w, h), interpolation: cv.INTER_AREA);

  final planes = <cv.Mat>[];
  if (small.channels == 1) {
    planes.add(small);
  } else {
    planes.add(cv.cvtColor(small, cv.COLOR_BGR2GRAY));
    // White paper on a coloured desk of equal brightness only separates here.
    planes.add(cv.split(cv.cvtColor(small, cv.COLOR_BGR2HSV))[1]);
  }

  final close = cv.getStructuringElement(cv.MORPH_RECT, (9, 9));
  final grow = cv.getStructuringElement(cv.MORPH_RECT, (3, 3));
  final found = <_Candidate>[];

  for (final plane in planes) {
    // Closing wipes out text so that only the outline of the sheet remains.
    final clean = cv.medianBlur(closeGaps(plane, close), 5);
    final masks = <cv.Mat>[
      for (final t in const [(12.0, 36.0), (35.0, 100.0)])
        cv.dilate(cv.canny(clean, t.$1, t.$2), grow, borderType: cv.BORDER_REPLICATE),
      cv.threshold(clean, 0, 255, cv.THRESH_BINARY | cv.THRESH_OTSU).$2,
    ];
    final edges = Uint8List.fromList(masks[0].data);
    if (cutOff) {
      // The frame closes the outline of a page that runs out of the photo.
      for (final open in masks.sublist(0, 2)) {
        masks.add(
          cv.rectangle(
            open.clone(),
            cv.Rect(0, 0, w, h),
            cv.Scalar(255, 0, 0, 0),
            thickness: 2,
          ),
        );
      }
    }
    for (final mask in masks) {
      final (contours, _) = cv.findContours(mask, cv.RETR_LIST, cv.CHAIN_APPROX_SIMPLE);
      for (var i = 0; i < contours.length; i++) {
        found.addAll(_evaluate(contours[i], edges, w, h, cutOff ? 2 : 1));
      }
    }
  }
  found.sort((a, b) => b.score.compareTo(a.score));
  return [
    for (final c in found) _Candidate(_tighten(c.quad).scale(1 / w, 1 / h), c.score),
  ];
}

/// Edges were thickened outwards; step back in so no desk shows at the rim.
Quad _tighten(Quad q) {
  final p = q.points;
  final c = (p[0] + p[1] + p[2] + p[3]) / 4;
  final tight = [for (final o in p) o + (c - o) / (c - o).distance * 2.5];
  return Quad(tight[0], tight[1], tight[2], tight[3]);
}

class _Candidate {
  const _Candidate(this.quad, this.score);
  final Quad quad;
  final double score;
}

List<_Candidate> _evaluate(
  cv.VecPoint contour,
  Uint8List edges,
  int w,
  int h,
  int maxCut,
) {
  if (contour.length < 4) return const [];
  final box = cv.boundingRect(contour);
  if (box.width * box.height < w * h * .1) return const [];

  final hull = cv.VecPoint.fromMat(cv.convexHull(contour));
  final hullArea = cv.contourArea(hull);
  if (hullArea < w * h * .1) return const [];

  final perimeter = cv.arcLength(hull, true);
  cv.VecPoint? poly;
  for (var e = .015; e <= .08; e += .01) {
    final p = cv.approxPolyDP(hull, e * perimeter, true);
    if (p.length == 4) poly = p;
    if (p.length <= 4) break;
  }
  List<Offset> corners(cv.VecPoint v) => [
    for (var i = 0; i < v.length; i++) Offset(v[i].x.toDouble(), v[i].y.toDouble()),
  ];
  final quads = <Quad>[
    if (poly != null) Quad.ordered(corners(poly)),
    ?_withoutCutCorners(corners(cv.approxPolyDP(hull, .008 * perimeter, true)), w, h),
  ];
  return [for (final q in quads) ?_rate(q, hullArea, edges, w, h, maxCut)];
}

/// Rebuilds the sheet behind an outline of five to eight sides, as left by a
/// folded or covered corner: its four longest sides are extended until they meet.
Quad? _withoutCutCorners(List<Offset> p, int w, int h) {
  final n = p.length;
  if (n < 5 || n > 8) return null;
  double length(int i) => (p[(i + 1) % n] - p[i]).distance;
  final order = [for (var i = 0; i < n; i++) i]
    ..sort((a, b) => length(b).compareTo(length(a)));
  final sides = order.take(4).toList()..sort();
  final out = <Offset>[];
  for (var i = 0; i < 4; i++) {
    final a = sides[i], b = sides[(i + 1) % 4];
    final o = _meet(p[a], p[(a + 1) % n], p[b], p[(b + 1) % n]);
    if (o == null) return null;
    // A corner may lie a little outside the photo, but not far.
    if (o.dx < -.1 * w || o.dx > 1.1 * w || o.dy < -.1 * h || o.dy > 1.1 * h) return null;
    out.add(Offset(o.dx.clamp(0, w - 1.0), o.dy.clamp(0, h - 1.0)));
  }
  return Quad.ordered(out);
}

/// Where the lines through [a], [b] and through [c], [d] cross.
Offset? _meet(Offset a, Offset b, Offset c, Offset d) {
  final u = b - a, v = d - c;
  final den = u.dx * v.dy - u.dy * v.dx;
  if (den.abs() < .05 * u.distance * v.distance) return null;
  final e = c - a;
  return a + u * ((e.dx * v.dy - e.dy * v.dx) / den);
}

_Candidate? _rate(Quad quad, double hullArea, Uint8List edges, int w, int h, int maxCut) {
  if (!quad.isConvex) return null;
  final area = quad.area;
  final fit = math.min(area, hullArea) / math.max(area, hullArea);
  if (fit < .88) return null;

  final p = quad.points;
  var regularity = 1.0;
  for (var i = 0; i < 4; i++) {
    final a = p[(i + 3) % 4] - p[i], b = p[(i + 1) % 4] - p[i];
    final cos = ((a.dx * b.dx + a.dy * b.dy) / (a.distance * b.distance)).abs();
    if (cos > .7) return null;
    regularity = math.min(regularity, 1 - cos);
  }

  // The photo frame itself also forms a rectangle.
  final mx = w * .015, my = h * .015;
  final onFrame = p.where(
    (o) => (o.dx < mx || o.dx > w - 1 - mx) && (o.dy < my || o.dy > h - 1 - my),
  );
  if (onFrame.length >= 3) return null;

  // A page running out of the photo has no edge there to be found. The other
  // sides then have to make the case, and for a large page only.
  final cut = [
    for (var i = 0; i < 4; i++)
      if (_alongFrame(p[i], p[(i + 1) % 4], w, h, mx, my)) i,
  ];
  final large = area > w * h * (cut.length == 1 ? .3 : .5);
  final skip = cut.length <= maxCut && large ? cut : const <int>[];
  final support = _edgeSupport(p, edges, w, h, skip) * (1 - .1 * skip.length);
  if (support < .45) return null;
  return _Candidate(
    quad,
    math.sqrt(area / (w * h)) * fit * support * support * (.5 + regularity / 2),
  );
}

bool _alongFrame(Offset a, Offset b, int w, int h, double mx, double my) =>
    (a.dx < mx && b.dx < mx) ||
    (a.dy < my && b.dy < my) ||
    (a.dx > w - 1 - mx && b.dx > w - 1 - mx) ||
    (a.dy > h - 1 - my && b.dy > h - 1 - my);

/// Share of the outline that lies on a real edge, taking the weaker sides
/// into account so one missing side is penalised. Sides in [skip] are left out.
double _edgeSupport(List<Offset> p, Uint8List edges, int w, int h, List<int> skip) {
  var total = 0.0, worst = 1.0;
  for (var i = 0; i < 4; i++) {
    if (skip.contains(i)) continue;
    final a = p[i], b = p[(i + 1) % 4];
    final n = math.max(8, ((b - a).distance / 3).round());
    var hit = 0;
    for (var s = 0; s <= n; s++) {
      final o = Offset.lerp(a, b, s / n)!;
      final x = o.dx.round(), y = o.dy.round();
      var found = false;
      for (var dy = -2; dy <= 2 && !found; dy++) {
        for (var dx = -2; dx <= 2 && !found; dx++) {
          final xx = x + dx, yy = y + dy;
          found = xx >= 0 && yy >= 0 && xx < w && yy < h && edges[yy * w + xx] != 0;
        }
      }
      if (found) hit++;
    }
    final r = hit / (n + 1);
    total += r / (4 - skip.length);
    worst = math.min(worst, r);
  }
  return (total + worst) / 2;
}

/// Pixels of a BGR photo with fast access.
class _Pixels {
  _Pixels(cv.Mat m)
    : w = m.cols,
      h = m.rows,
      channels = m.channels,
      data = Uint8List.fromList(m.data);
  final int w, h, channels;
  final Uint8List data;

  int at(Offset o, int c) {
    final x = o.dx.round().clamp(0, w - 1), y = o.dy.round().clamp(0, h - 1);
    return data[(y * w + x) * channels + c];
  }
}

/// Moves every side of [rough] onto the nearest straight edge of the paper.
/// Null when the outline does not separate paper from something else; otherwise
/// the score is lowered by the share of the outline that does not.
_Candidate? _fitToPaper(_Pixels img, _Candidate candidate) {
  final rough = candidate.quad;
  final w = img.w, h = img.h;
  final p = rough.scale(w.toDouble(), h.toDouble()).points;
  final mx = w * .015, my = h * .015;
  final lines = <(Offset, Offset)>[];
  final separation = <double>[];
  for (var i = 0; i < 4; i++) {
    final a = p[i], b = p[(i + 1) % 4];
    if (_alongFrame(a, b, w, h, mx, my)) {
      // All of the paper that is in the photo, up to the last pixel.
      Offset snap(Offset o) => Offset(
        math.max(a.dx, b.dx) < mx
            ? 0
            : math.min(a.dx, b.dx) > w - 1 - mx
            ? w.toDouble()
            : o.dx,
        math.max(a.dy, b.dy) < my
            ? 0
            : math.min(a.dy, b.dy) > h - 1 - my
            ? h.toDouble()
            : o.dy,
      );
      lines.add((snap(a), snap(b)));
      continue;
    }
    var line = _fitSide(img, a, b) ?? (a, b);
    var share = _separation(img, line.$1, line.$2);
    if (share < .5) {
      // Probably a printed rule. A little too much is better than losing text.
      line = (a, b);
      share = _separation(img, a, b);
    }
    lines.add(line);
    separation.add(share);
  }
  // The paper continues on both sides of a printed frame. Two sides are enough
  // because the sheet may lie on another white one.
  if (separation.where((s) => s > .5).length < 2) return null;
  final mean = separation.reduce((a, b) => a + b) / separation.length;
  final score = candidate.score * mean * mean;
  final out = <Offset>[];
  for (var i = 0; i < 4; i++) {
    final before = lines[(i + 3) % 4], after = lines[i];
    final o = _meet(before.$1, before.$2, after.$1, after.$2);
    if (o == null || (o - p[i]).distance > .06 * math.max(w, h)) {
      return _Candidate(rough, score);
    }
    out.add(Offset((o.dx / w).clamp(0, 1), (o.dy / h).clamp(0, 1)));
  }
  final quad = Quad(out[0], out[1], out[2], out[3]);
  return _Candidate(quad.isConvex ? quad : rough, score);
}

/// Fits a line to the paper edge near the side from [a] to [b], which run
/// clockwise, so that the page is on the right.
(Offset, Offset)? _fitSide(_Pixels img, Offset a, Offset b) {
  final length = (b - a).distance;
  final along = (b - a) / length;
  final inward = Offset(-along.dy, along.dx);
  final reach = (math.max(img.w, img.h) * .02).round();
  final n = (length / 10).round().clamp(12, 90);
  final edge = <Offset>[]; // distance along the side, distance inwards
  for (var s = 0; s < n; s++) {
    final t = length * (.05 + .9 * s / (n - 1));
    final base = a + along * t;
    var best = 0.0, at = 0;
    for (var d = -reach; d <= reach; d++) {
      var step = 0;
      for (var c = 0; c < img.channels; c++) {
        var diff = 0;
        for (var j = 1; j <= 3; j++) {
          diff += img.at(base + inward * (d + j - .5), c);
          diff -= img.at(base + inward * (d - j + .5), c);
        }
        step += diff.abs();
      }
      if (step <= 24 * img.channels) continue;
      // Printed rules are often stronger than the rim of the paper, but have
      // paper on both sides. Of equal edges the nearer one is likelier.
      final there = base + inward * d.toDouble();
      final value =
          step * (_differs(img, there, inward) ? 1 : .2) * (1 - .4 * d.abs() / reach);
      if (value > best) {
        best = value;
        at = d;
      }
    }
    if (best > 0) edge.add(Offset(t, at.toDouble()));
  }
  if (edge.length < n * .35) return null;

  // The line most points agree on; text, fingers and folds are outvoted.
  var inliers = const <Offset>[];
  for (var i = 0; i < edge.length; i++) {
    for (var j = i + edge.length ~/ 4; j < edge.length; j += 2) {
      final m = (edge[j].dy - edge[i].dy) / (edge[j].dx - edge[i].dx);
      if (!m.isFinite || m.abs() > .08) continue;
      final near = [
        for (final e in edge)
          if ((edge[i].dy + m * (e.dx - edge[i].dx) - e.dy).abs() < 1.6) e,
      ];
      if (near.length > inliers.length) inliers = near;
    }
  }
  if (inliers.length < n * .35) return null;
  final cx = inliers.fold(0.0, (v, e) => v + e.dx) / inliers.length;
  final cy = inliers.fold(0.0, (v, e) => v + e.dy) / inliers.length;
  var sxy = 0.0, sxx = 0.0;
  for (final e in inliers) {
    sxy += (e.dx - cx) * (e.dy - cy);
    sxx += (e.dx - cx) * (e.dx - cx);
  }
  if (sxx == 0) return null;
  final m = sxy / sxx;
  // One and a half pixels inwards, so that the blurred rim stays out.
  Offset point(double t) => a + along * t + inward * (cy + m * (t - cx) + 1.5);
  return (point(0), point(length));
}

/// Share of a line along which its two sides differ, away from the line itself:
/// high at the rim of the paper, low along a printed rule.
double _separation(_Pixels img, Offset a, Offset b) {
  final length = (b - a).distance;
  final along = (b - a) / length;
  final inward = Offset(-along.dy, along.dx);
  var differing = 0;
  for (var s = 1; s < 40; s++) {
    final base = a + along * (length * s / 40);
    if (_differs(img, base, inward)) differing++;
  }
  return differing / 39;
}

/// Whether the areas a few pixels to both sides of [at] differ in colour.
bool _differs(_Pixels img, Offset at, Offset inward) {
  for (var c = 0; c < img.channels; c++) {
    var diff = 0;
    for (var j = 7; j < 15; j++) {
      diff += img.at(at + inward * j.toDouble(), c);
      diff -= img.at(at - inward * j.toDouble(), c);
    }
    if (diff.abs() > 6 * 8) return true;
  }
  return false;
}
