import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:dartcv4/dartcv.dart' as cv;

import 'quad.dart';

const _workSize = 480;

/// Morphological closing. The binding treats everything outside the image as
/// black by default, which would draw a false frame around it.
cv.Mat closeGaps(cv.Mat m, cv.Mat kernel) =>
    cv.morphologyEx(m, cv.MORPH_CLOSE, kernel, borderType: cv.BORDER_REPLICATE);

/// Finds the sheet of paper in a BGR or grayscale image, or null when nothing
/// looks convincingly like a page.
Quad? detectPage(cv.Mat image) {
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
  _Candidate? best;

  for (final plane in planes) {
    // Closing wipes out text so that only the outline of the sheet remains.
    final clean = cv.medianBlur(closeGaps(plane, close), 5);
    final masks = <cv.Mat>[
      for (final t in const [(12.0, 36.0), (35.0, 100.0)])
        cv.dilate(cv.canny(clean, t.$1, t.$2), grow, borderType: cv.BORDER_REPLICATE),
      cv.threshold(clean, 0, 255, cv.THRESH_BINARY | cv.THRESH_OTSU).$2,
    ];
    final edges = Uint8List.fromList(masks[0].data);
    for (final mask in masks) {
      final (contours, _) = cv.findContours(mask, cv.RETR_LIST, cv.CHAIN_APPROX_SIMPLE);
      for (var i = 0; i < contours.length; i++) {
        final c = _evaluate(contours[i], edges, w, h);
        if (c != null && (best == null || c.score > best.score)) best = c;
      }
    }
  }
  if (best == null) return null;
  // Edges were thickened outwards; step back in so no desk shows at the rim.
  final p = best.quad.points;
  final c = (p[0] + p[1] + p[2] + p[3]) / 4;
  final tight = [for (final o in p) o + (c - o) / (c - o).distance * 2.5];
  return Quad(tight[0], tight[1], tight[2], tight[3]).scale(1 / w, 1 / h);
}

class _Candidate {
  const _Candidate(this.quad, this.score);
  final Quad quad;
  final double score;
}

_Candidate? _evaluate(cv.VecPoint contour, Uint8List edges, int w, int h) {
  if (contour.length < 4) return null;
  final box = cv.boundingRect(contour);
  if (box.width * box.height < w * h * .1) return null;

  final hull = cv.VecPoint.fromMat(cv.convexHull(contour));
  final hullArea = cv.contourArea(hull);
  if (hullArea < w * h * .1) return null;

  final perimeter = cv.arcLength(hull, true);
  cv.VecPoint? poly;
  for (var e = .015; e <= .08; e += .01) {
    final p = cv.approxPolyDP(hull, e * perimeter, true);
    if (p.length == 4) poly = p;
    if (p.length <= 4) break;
  }
  if (poly == null) return null;

  final quad = Quad.ordered([
    for (var i = 0; i < 4; i++) Offset(poly[i].x.toDouble(), poly[i].y.toDouble()),
  ]);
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

  final support = _edgeSupport(p, edges, w, h);
  if (support < .45) return null;
  return _Candidate(
    quad,
    math.sqrt(area / (w * h)) * fit * support * support * (.5 + regularity / 2),
  );
}

/// Share of the outline that lies on a real edge, taking the weaker sides
/// into account so one missing side is penalised.
double _edgeSupport(List<Offset> p, Uint8List edges, int w, int h) {
  var total = 0.0, worst = 1.0;
  for (var i = 0; i < 4; i++) {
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
    total += r / 4;
    worst = math.min(worst, r);
  }
  return (total + worst) / 2;
}
