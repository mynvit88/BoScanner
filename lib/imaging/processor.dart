import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dartcv4/dartcv.dart' as cv;

import '../models/models.dart';
import 'auto_capture.dart';
import 'deskew.dart';
import 'detector.dart';
import 'quad.dart';

/// Longest side kept for photos: about 300 dpi on A4.
const maxPhotoSide = 3508;
const _thumbSide = 480;

/// ISO ID-1 cards (identity cards, driving licences): 85.6 x 54 mm.
const idCardRatio = 85.6 / 53.98;

class ImageReadException implements Exception {
  const ImageReadException();
  @override
  String toString() => 'Không đọc được ảnh này';
}

// ---------------------------------------------------------------------------
// Background entry points. All OpenCV work happens off the UI isolate.

/// Stores an upright, size-limited JPEG copy of [source] at [target].
Future<void> importPhoto(String source, String target) async {
  final ok = await Isolate.run(() {
    final img = cv.imdecode(File(source).readAsBytesSync(), cv.IMREAD_COLOR);
    if (img.isEmpty) return false;
    _writeJpeg(target, _limit(img, maxPhotoSide), 93);
    return true;
  });
  if (ok) return;

  // Formats OpenCV cannot open, such as HEIC, go through the system decoder.
  final Uint8List png;
  try {
    final codec = await ui.instantiateImageCodec(await File(source).readAsBytes());
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    png = data!.buffer.asUint8List();
    frame.image.dispose();
    codec.dispose();
  } catch (_) {
    throw const ImageReadException();
  }
  await Isolate.run(() {
    _writeJpeg(target, _limit(cv.imdecode(png, cv.IMREAD_COLOR), maxPhotoSide), 93);
  });
}

Future<Quad?> detectInFile(String path) => Isolate.run(() => findPage(_read(path)));

/// A tighter crop than [current] for the photo at [path], see [recropPage].
Future<Quad?> recropInFile(String path, Quad current, {bool wholePhoto = true}) =>
    Isolate.run(() => recropPage(_read(path), current, _flatten, wholePhoto: wholePhoto));

/// Detects a page in one plane of a live camera frame and measures focus and
/// light. [bytesPerPixel] is 1 for luminance (Android) and 4 for BGRA (iOS).
Future<FrameReading> readFrame(
  Uint8List bytes, {
  required int width,
  required int height,
  required int rowStride,
  required int bytesPerPixel,
}) {
  // Sampling here keeps the copy sent to the other isolate small.
  final step = math.max(1, math.max(width, height) ~/ 480);
  final w = width ~/ step, h = height ~/ step;
  final gray = Uint8List(w * h);
  final g = bytesPerPixel == 4 ? 1 : 0;
  for (var y = 0, o = 0; y < h; y++) {
    var i = y * step * rowStride + g;
    for (var x = 0; x < w; x++, i += step * bytesPerPixel) {
      gray[o++] = bytes[i];
    }
  }
  // Focus only shows at full resolution, so it is measured on small patches
  // spread over the middle of the frame.
  final side = math.min(_patchSide, math.min(width, height) ~/ 4);
  final patches = Uint8List(side * side * 9);
  for (var n = 0, o = 0; n < 9; n++) {
    final left = width * (n % 3 + 1) ~/ 4 - side ~/ 2;
    final top = height * (n ~/ 3 + 1) ~/ 4 - side ~/ 2;
    for (var y = 0; y < side; y++) {
      var i = (top + y) * rowStride + left * bytesPerPixel + g;
      for (var x = 0; x < side; x++, i += bytesPerPixel) {
        patches[o++] = bytes[i];
      }
    }
  }
  return Isolate.run(() {
    final m = cv.Mat.zeros(h, w, cv.MatType.CV_8UC1);
    m.data.setAll(0, gray);
    return FrameReading(
      quad: detectPage(m),
      sharpness: _sharpness(patches, side),
      light: gray.fold(0, (a, b) => a + b) / gray.length,
    );
  });
}

const _patchSide = 96;

/// Mean squared Laplacian of the most detailed patch; the others may be blank.
double _sharpness(Uint8List px, int side) {
  var best = 0.0;
  for (var at = 0; at < px.length; at += side * side) {
    var sum = 0;
    for (var y = 1; y < side - 1; y++) {
      for (var x = 1; x < side - 1; x++) {
        final i = at + y * side + x;
        final d = 4 * px[i] - px[i - 1] - px[i + 1] - px[i - side] - px[i + side];
        sum += d * d;
      }
    }
    best = math.max(best, sum / ((side - 2) * (side - 2)));
  }
  return best;
}

/// Slant of the text inside [quad] of the photo at [path], see [measureSkew].
Future<double> skewInFile(String path, Quad quad) =>
    Isolate.run(() => measureSkew(_flatten(_read(path), quad)));

/// Splits a photographed book spread into its left and right pages.
Future<(Quad, Quad)> splitBook(String path, Quad quad) => Isolate.run(() {
  final img = _read(path);
  final size = quad.scale(img.cols.toDouble(), img.rows.toDouble()).flatSize;
  final wide = size.width >= size.height;
  return quad.split(_findSpine(_flatten(img, quad), wide), vertical: wide);
});

class RenderJob {
  const RenderJob({
    required this.source,
    required this.image,
    required this.thumb,
    required this.edit,
  });
  final String source, image, thumb;
  final PageEdit edit;
}

Future<void> renderPage(RenderJob job) => Isolate.run(() {
  final out = applyFilter(_geometry(_read(job.source), job.edit), job.edit.filter);
  _writeJpeg(job.image, out, 90);
  _writeJpeg(job.thumb, _limit(out, _thumbSide), 85);
});

/// Small previews of every filter, in [PageFilter.values] order.
Future<List<Uint8List>> filterPreviews(String source, PageEdit edit) => Isolate.run(() {
  final page = _limit(_geometry(_limit(_read(source), 1000), edit), 360);
  return [for (final f in PageFilter.values) _encode(applyFilter(page, f), 80)];
});

/// Puts the sides of an ID card on one A4 sheet at real size, 300 dpi.
Future<Uint8List> composeIdSheet(
  List<String> paths, {
  int quality = 92,
}) => Isolate.run(() {
  const w = 2480, h = 3508, pxPerMm = 300 / 25.4;
  final sheet = cv.Mat.fromScalar(h, w, cv.MatType.CV_8UC3, cv.Scalar(255, 255, 255, 0));
  final slot = h ~/ (paths.length + 1);
  for (var i = 0; i < paths.length; i++) {
    final img = _read(paths[i]);
    final long = math.max(img.cols, img.rows), short = math.min(img.cols, img.rows);
    // Passport pages are 125 mm wide; everything card-shaped is 85.6 mm.
    final mm = ((long / short) - idCardRatio).abs() < .08 ? 85.6 : 125.0;
    final k = math.min(mm * pxPerMm / long, (slot - 60) / img.rows);
    final cw = (img.cols * k).round(), ch = (img.rows * k).round();
    final card = cv.resize(img, (
      cw,
      ch,
    ), interpolation: k < 1 ? cv.INTER_AREA : cv.INTER_CUBIC);
    card.copyTo(sheet.region(cv.Rect((w - cw) ~/ 2, slot * (i + 1) - ch ~/ 2, cw, ch)));
  }
  return _encode(sheet, quality);
});

/// JPEG bytes of a finished page, shrunk to [maxSide].
Future<Uint8List> encodePage(String path, {required int maxSide, required int quality}) =>
    Isolate.run(() => _encode(_limit(_read(path), maxSide), quality));

// ---------------------------------------------------------------------------
// Synchronous building blocks.

cv.Mat _read(String path) {
  final img = cv.imdecode(File(path).readAsBytesSync(), cv.IMREAD_COLOR);
  if (img.isEmpty) throw const ImageReadException();
  return img;
}

Uint8List _encode(cv.Mat m, int quality) {
  final (ok, bytes) = cv.imencode(
    '.jpg',
    m,
    params: cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, quality]),
  );
  if (!ok) throw const ImageReadException();
  return bytes;
}

void _writeJpeg(String path, cv.Mat m, int quality) =>
    File(path).writeAsBytesSync(_encode(m, quality), flush: true);

cv.Mat _limit(cv.Mat m, int side) {
  final long = math.max(m.cols, m.rows);
  if (long <= side) return m;
  final k = side / long;
  return cv.resize(m, (
    math.max(1, (m.cols * k).round()),
    math.max(1, (m.rows * k).round()),
  ), interpolation: cv.INTER_AREA);
}

cv.Mat _geometry(cv.Mat img, PageEdit edit) {
  final flat = straighten(
    _flatten(img, edit.quad, card: edit.kind == PageKind.idCard),
    edit.skew,
  );
  return switch (edit.turns % 4) {
    1 => cv.rotate(flat, cv.ROTATE_90_CLOCKWISE),
    2 => cv.rotate(flat, cv.ROTATE_180),
    3 => cv.rotate(flat, cv.ROTATE_90_COUNTERCLOCKWISE),
    _ => flat,
  };
}

/// Cuts out [quad] and removes the perspective.
cv.Mat _flatten(cv.Mat img, Quad quad, {bool card = false}) {
  final q = quad.scale(img.cols.toDouble(), img.rows.toDouble());
  final size = q.paperSize(ui.Size(img.cols.toDouble(), img.rows.toDouble()));
  var w = math.max(16.0, size.width), h = math.max(16.0, size.height);
  if (card) {
    // Perspective distorts the measured ratio; real cards have a fixed one.
    final r = math.max(w, h) / math.min(w, h);
    if (r > 1.4 && r < 1.8) {
      w > h ? h = w / idCardRatio : w = h / idCardRatio;
    }
  }
  cv.VecPoint2f vec(List<ui.Offset> p) =>
      cv.VecPoint2f.fromList([for (final o in p) cv.Point2f(o.dx, o.dy)]);
  final m = cv.getPerspectiveTransform2f(
    vec(q.points),
    vec([ui.Offset.zero, ui.Offset(w, 0), ui.Offset(w, h), ui.Offset(0, h)]),
  );
  return cv.warpPerspective(
    img,
    m,
    (w.round(), h.round()),
    flags: cv.INTER_LINEAR,
    borderMode: cv.BORDER_REPLICATE,
  );
}

cv.Mat applyFilter(cv.Mat img, PageFilter filter) {
  switch (filter) {
    case PageFilter.original:
      return img;
    case PageFilter.lighten:
      final even = _evenLight(img);
      return cv.addWeighted(img, .35, even, .65, 0);
    case PageFilter.magic:
      final hsv = cv.split(cv.cvtColor(_evenLight(img), cv.COLOR_BGR2HSV));
      // Faint tints left on the paper are dropped, real colours are boosted.
      final sat = cv.LUT(hsv[1], _curve((x) => x < .06 ? x * .4 : x * 1.35));
      final val = cv.LUT(hsv[2], _levels(.22, .88));
      return cv.cvtColor(
        cv.merge(cv.VecMat.fromList([hsv[0], sat, val])),
        cv.COLOR_HSV2BGR,
      );
    case PageFilter.gray:
      return cv.LUT(_evenLight(cv.cvtColor(img, cv.COLOR_BGR2GRAY)), _levels(.15, .92));
    case PageFilter.bw:
      final gray = cv.gaussianBlur(_evenLight(cv.cvtColor(img, cv.COLOR_BGR2GRAY)), (
        3,
        3,
      ), 0);
      final block = math.max(15, math.max(img.cols, img.rows) ~/ 60) | 1;
      final local = cv.adaptiveThreshold(
        gray,
        255,
        cv.ADAPTIVE_THRESH_GAUSSIAN_C,
        cv.THRESH_BINARY,
        block,
        14,
      );
      // Large solid areas have no local contrast and would turn hollow.
      final solid = cv.threshold(gray, 100, 255, cv.THRESH_BINARY).$2;
      return cv.bitwiseAND(local, solid);
  }
}

/// Divides out shadows and uneven lighting, estimated from a small copy in
/// which the text has been removed.
cv.Mat _evenLight(cv.Mat img) {
  final small = _limit(img, 600);
  final kernel = cv.getStructuringElement(cv.MORPH_ELLIPSE, (13, 13));
  final paper = cv.medianBlur(
    cv.dilate(small, kernel, borderType: cv.BORDER_REPLICATE),
    31,
  );
  final light = cv.resize(paper, (img.cols, img.rows), interpolation: cv.INTER_LINEAR);
  return cv.divide(img, light, scale: 255);
}

cv.Mat _curve(double Function(double) f) => cv.Mat.fromList(1, 256, cv.MatType.CV_8UC1, [
  for (var i = 0; i < 256; i++) (f(i / 255) * 255).round().clamp(0, 255),
]);

cv.Mat _levels(double black, double white) =>
    _curve((x) => (x - black) / (white - black));

/// The gutter of a book is its darkest line near the middle.
double _findSpine(cv.Mat flat, bool wide) {
  var gray = cv.cvtColor(_limit(flat, 400), cv.COLOR_BGR2GRAY);
  if (!wide) gray = cv.rotate(gray, cv.ROTATE_90_CLOCKWISE);
  // Closing removes text, which would otherwise look dark too.
  gray = closeGaps(gray, cv.getStructuringElement(cv.MORPH_RECT, (3, 9)));
  final w = gray.cols, h = gray.rows, px = gray.data;
  final column = List<double>.generate(w, (x) {
    var s = 0;
    for (var y = 0; y < h; y++) {
      s += px[y * w + x];
    }
    return s / h;
  });
  final from = (w * .4).round(), to = (w * .6).round();
  var best = w ~/ 2;
  for (var x = from; x < to; x++) {
    if (column[x] < column[best]) best = x;
  }
  final mean = column.sublist(from, to).reduce((a, b) => a + b) / (to - from);
  // Without a visible gutter the middle is the safest choice.
  if (mean - column[best] < 8) return .5;
  final at = (best + .5) / w;
  // Rotating clockwise put the top of the photo on the right.
  return wide ? at : 1 - at;
}
