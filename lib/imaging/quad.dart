import 'dart:math' as math;
import 'dart:ui';

/// Four page corners in image coordinates normalised to 0..1, stored
/// clockwise from the top left.
class Quad {
  const Quad(this.tl, this.tr, this.br, this.bl);

  static const full = Quad(Offset.zero, Offset(1, 0), Offset(1, 1), Offset(0, 1));

  /// Starting point for manual cropping when no page was detected.
  static const inset = Quad(
    Offset(.06, .06),
    Offset(.94, .06),
    Offset(.94, .94),
    Offset(.06, .94),
  );

  final Offset tl, tr, br, bl;

  List<Offset> get points => [tl, tr, br, bl];

  /// Orders four arbitrary points clockwise from the top left.
  factory Quad.ordered(List<Offset> pts) {
    assert(pts.length == 4);
    final c = pts.reduce((a, b) => a + b) / 4;
    final s = [...pts]..sort((a, b) => (a - c).direction.compareTo((b - c).direction));
    var start = 0;
    for (var i = 1; i < 4; i++) {
      if (s[i].dx + s[i].dy < s[start].dx + s[start].dy) start = i;
    }
    return Quad(s[start], s[(start + 1) % 4], s[(start + 2) % 4], s[(start + 3) % 4]);
  }

  factory Quad.fromJson(List<dynamic> v) {
    Offset at(int i) => Offset((v[i] as num).toDouble(), (v[i + 1] as num).toDouble());
    return Quad(at(0), at(2), at(4), at(6));
  }

  List<double> toJson() => [
    for (final p in points) ...[p.dx, p.dy],
  ];

  Quad withPoint(int i, Offset p) {
    final v = points..[i] = p;
    return Quad(v[0], v[1], v[2], v[3]);
  }

  Quad scale(double w, double h) {
    Offset f(Offset p) => Offset(p.dx * w, p.dy * h);
    return Quad(f(tl), f(tr), f(br), f(bl));
  }

  /// The same corners after the image is turned clockwise by [quarterTurns].
  Quad rotated(int quarterTurns) {
    var pts = points;
    for (var i = 0; i < quarterTurns % 4; i++) {
      pts = [for (final p in pts) Offset(1 - p.dy, p.dx)];
    }
    return Quad.ordered(pts);
  }

  double get area {
    final p = points;
    var a = 0.0;
    for (var i = 0; i < 4; i++) {
      final q = p[(i + 1) % 4];
      a += p[i].dx * q.dy - q.dx * p[i].dy;
    }
    return a.abs() / 2;
  }

  /// Largest distance between matching corners.
  double distanceTo(Quad other) => [
    for (var i = 0; i < 4; i++) (points[i] - other.points[i]).distance,
  ].reduce(math.max);

  /// True when every corner turns the same way, i.e. the crop is usable.
  bool get isConvex {
    final p = points;
    for (var i = 0; i < 4; i++) {
      final a = p[(i + 1) % 4] - p[i];
      final b = p[(i + 2) % 4] - p[(i + 1) % 4];
      if (a.dx * b.dy - a.dy * b.dx <= 1e-6) return false;
    }
    return true;
  }

  /// True when the page is seen nearly straight on: opposite sides look equally
  /// long and the corners square. Call on a quad in pixel coordinates.
  bool get isFrontal {
    final p = points;
    final side = [for (var i = 0; i < 4; i++) p[(i + 1) % 4] - p[i]];
    for (var i = 0; i < 4; i++) {
      final a = side[i], next = side[(i + 1) % 4], opposite = side[(i + 2) % 4];
      if (a.distance < opposite.distance * .85) return false;
      final cos = (a.dx * next.dx + a.dy * next.dy) / (a.distance * next.distance);
      if (cos.abs() > .2) return false;
    }
    return true;
  }

  /// Size of the flattened page. Call on a quad in pixel coordinates.
  Size get flatSize => Size(
    math.max((tr - tl).distance, (br - bl).distance),
    math.max((bl - tl).distance, (br - tr).distance),
  );

  /// Size of the flattened page with its true proportions, for a quad in pixels
  /// of a photo of size [photo].
  ///
  /// A sheet shot at an angle looks shorter than it is. Its real aspect ratio
  /// follows from the corners once the focal length is known (Zhang & He,
  /// "Whiteboard scanning"); phone main cameras are all close to 28 mm.
  Size paperSize(Size photo) {
    final flat = flatSize;
    if (flat.isEmpty) return flat;
    final c = photo.center(Offset.zero);
    final f = .78 * photo.longestSide;
    List<double> ray(Offset p) => [(p.dx - c.dx) / f, (p.dy - c.dy) / f, 1];
    List<double> cross(List<double> a, List<double> b) => [
      a[1] * b[2] - a[2] * b[1],
      a[2] * b[0] - a[0] * b[2],
      a[0] * b[1] - a[1] * b[0],
    ];
    double dot(List<double> a, List<double> b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

    final m1 = ray(tl), m2 = ray(tr), m3 = ray(bl), m4 = ray(br);
    final diagonal = cross(m1, m4);
    final k2 = dot(diagonal, m3) / dot(cross(m2, m4), m3);
    final k3 = dot(diagonal, m2) / dot(cross(m3, m4), m2);
    final across = [for (var i = 0; i < 3; i++) k2 * m2[i] - m1[i]];
    final down = [for (var i = 0; i < 3; i++) k3 * m3[i] - m1[i]];
    final measured = flat.width / flat.height;
    final ratio = math.sqrt(dot(across, across) / dot(down, down));
    // Anything further off comes from bad corners rather than perspective.
    if (!ratio.isFinite || ratio / measured > 1.7 || measured / ratio > 1.7) return flat;
    return ratio > measured
        ? Size(flat.height * ratio, flat.height)
        : Size(flat.width, flat.width / ratio);
  }

  /// Maps a point of the flattened page (0..1) back into the photo.
  Offset project(double u, double v) {
    final s = tl - tr + br - bl;
    final d1 = tr - br, d2 = bl - br;
    final den = d1.dx * d2.dy - d2.dx * d1.dy;
    if (den.abs() < 1e-12) return tl;
    final g = (s.dx * d2.dy - d2.dx * s.dy) / den;
    final h = (d1.dx * s.dy - s.dx * d1.dy) / den;
    final w = g * u + h * v + 1;
    return Offset(
      ((tr.dx - tl.dx + g * tr.dx) * u + (bl.dx - tl.dx + h * bl.dx) * v + tl.dx) / w,
      ((tr.dy - tl.dy + g * tr.dy) * u + (bl.dy - tl.dy + h * bl.dy) * v + tl.dy) / w,
    );
  }

  /// Splits an open book at [at] (0..1) along its width, or along its height
  /// when [vertical] is false.
  (Quad, Quad) split(double at, {bool vertical = true}) {
    if (vertical) {
      final t = project(at, 0), b = project(at, 1);
      return (Quad(tl, t, b, bl), Quad(t, tr, br, b));
    }
    final l = project(0, at), r = project(1, at);
    return (Quad(tl, tr, r, l), Quad(l, r, br, bl));
  }
}
