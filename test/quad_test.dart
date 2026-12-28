import 'dart:math';
import 'dart:ui';

import 'package:bo_scanner/imaging/quad.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const q = Quad(Offset(.2, .1), Offset(.8, .2), Offset(.9, .9), Offset(.1, .8));

  void same(Offset a, Offset b) =>
      expect((a - b).distance, lessThan(1e-9), reason: '$a $b');

  test('orders corners clockwise from the top left', () {
    final o = Quad.ordered([q.br, q.tl, q.bl, q.tr]);
    expect(o.points, q.points);
  });

  test('project maps page corners onto photo corners', () {
    same(q.project(0, 0), q.tl);
    same(q.project(1, 0), q.tr);
    same(q.project(1, 1), q.br);
    same(q.project(0, 1), q.bl);
  });

  test('split halves share the gutter', () {
    final (l, r) = q.split(.5);
    same(l.tr, r.tl);
    same(l.br, r.bl);
    expect(l.area + r.area, closeTo(q.area, 1e-9));
    final (t, b) = q.split(.5, vertical: false);
    same(t.bl, b.tl);
    expect(t.area + b.area, closeTo(q.area, 1e-9));
  });

  test('four quarter turns are a no-op', () {
    final r = q.rotated(1).rotated(3);
    for (var i = 0; i < 4; i++) {
      same(r.points[i], q.points[i]);
    }
  });

  test('recovers A4 proportions from a tilted shot', () {
    const photo = Size(3000, 4000);
    for (final tilt in [0.0, .3, .6]) {
      Offset shoot(double x, double y) {
        final z = 420 + y * sin(tilt);
        return Offset(1500 + 3120 * x / z, 2000 + 3120 * y * cos(tilt) / z);
      }

      final seen = Quad(
        shoot(-105, -148.5),
        shoot(105, -148.5),
        shoot(105, 148.5),
        shoot(-105, 148.5),
      );
      final s = seen.paperSize(photo);
      expect(s.width / s.height, closeTo(210 / 297, .01), reason: 'tilt $tilt');
    }
  });

  test('crossed corners are not convex', () {
    expect(q.isConvex, isTrue);
    expect(Quad(q.tr, q.tl, q.br, q.bl).isConvex, isFalse);
  });

  test('json round trip', () => expect(Quad.fromJson(q.toJson()).points, q.points));
}
