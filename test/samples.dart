import 'dart:io';
import 'dart:math';
import 'dart:ui' show Offset;

import 'package:bo_scanner/imaging/quad.dart';
import 'package:dartcv4/dartcv.dart' as cv;

cv.Scalar bgr(int b, int g, int r) =>
    cv.Scalar(b.toDouble(), g.toDouble(), r.toDouble(), 0);

/// A page with text lines, a red stamp and a blue heading.
cv.Mat drawPage(int w, int h, {bool gutter = false}) {
  final m = cv.Mat.fromScalar(h, w, cv.MatType.CV_8UC3, bgr(238, 242, 244));
  final cols = gutter ? 2 : 1;
  for (var c = 0; c < cols; c++) {
    final x0 = w * c ~/ cols + 50;
    cv.putText(
      m,
      'INVOICE ${c + 1}',
      cv.Point(x0, 110),
      cv.FONT_HERSHEY_SIMPLEX,
      1.8,
      bgr(170, 70, 20),
      thickness: 5,
    );
    for (var y = 180; y < h - 200; y += 44) {
      cv.putText(
        m,
        'Lorem ipsum dolor 12345',
        cv.Point(x0, y),
        cv.FONT_HERSHEY_SIMPLEX,
        .9,
        bgr(40, 40, 40),
        thickness: 2,
      );
    }
    cv.circle(m, cv.Point(x0 + 90, h - 110), 60, bgr(40, 40, 210), thickness: 8);
  }
  if (gutter) {
    for (var d = 0; d < 26; d++) {
      final v = 90 + d * 6;
      cv.line(m, cv.Point(w ~/ 2 - d, 0), cv.Point(w ~/ 2 - d, h), bgr(v, v, v));
      cv.line(m, cv.Point(w ~/ 2 + d, 0), cv.Point(w ~/ 2 + d, h), bgr(v, v, v));
    }
  }
  return m;
}

/// Photographs [page] lying on a [desk] at [quad], with a shadow gradient and
/// sensor noise.
cv.Mat photograph(cv.Mat page, Quad quad, cv.Scalar desk, {int w = 1500, int h = 2000}) {
  cv.VecPoint2f vec(List<Offset> p) =>
      cv.VecPoint2f.fromList([for (final o in p) cv.Point2f(o.dx, o.dy)]);
  final pw = page.cols.toDouble(), ph = page.rows.toDouble();
  final m = cv.getPerspectiveTransform2f(
    vec([Offset.zero, Offset(pw, 0), Offset(pw, ph), Offset(0, ph)]),
    vec(quad.scale(w.toDouble(), h.toDouble()).points),
  );
  final out = cv.warpPerspective(page, m, (w, h), borderValue: desk);
  final d = out.data;
  final rnd = Random(7);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final light = 1 - .45 * (x / w * .6 + y / h * .4);
      final noise = rnd.nextInt(13) - 6;
      for (var c = 0; c < 3; c++) {
        final i = (y * w + x) * 3 + c;
        d[i] = (d[i] * light + noise).round().clamp(0, 255);
      }
    }
  }
  return out;
}

String saveJpeg(Directory dir, String name, cv.Mat m) {
  final path = '${dir.path}/$name.jpg';
  File(path).writeAsBytesSync(cv.imencode('.jpg', m).$2);
  return path;
}

const samplePose = Quad(
  Offset(.16, .12),
  Offset(.85, .17),
  Offset(.93, .88),
  Offset(.08, .84),
);
