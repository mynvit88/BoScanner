import 'dart:io';

import 'package:bo_scanner/data/library.dart';
import 'package:bo_scanner/imaging/detector.dart';
import 'package:bo_scanner/imaging/quad.dart';
import 'package:bo_scanner/ui/page_screen.dart';
import 'package:dartcv4/dartcv.dart' as cv;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'samples.dart';

/// Covers the top right corner of [page], as if folded away to a desk of
/// colour [desk].
cv.Mat folded(cv.Mat page, cv.Scalar desk) {
  final w = page.cols;
  cv.fillPoly(
    page,
    cv.VecVecPoint.fromList([
      [cv.Point(w, 0), cv.Point(w - 130, 0), cv.Point(w, 130)],
    ]),
    desk,
  );
  return page;
}

cv.Mat withTable(cv.Mat page) => cv.rectangle(
  page,
  cv.Rect(60, 150, page.cols - 120, page.rows - 400),
  bgr(30, 30, 30),
  thickness: 6,
);

void main() {
  final desk = bgr(40, 60, 90);

  test('corners are exact, also with a folded corner or a table', () {
    for (final page in [
      drawPage(1000, 1414),
      folded(drawPage(1000, 1414), desk),
      withTable(drawPage(1000, 1414)),
    ]) {
      final found = findPage(photograph(page, samplePose, desk));
      expect(found!.distanceTo(samplePose), lessThan(.006));
    }
  });

  test('a page may leave the photo on two sides', () {
    const poses = [
      Quad(Offset(-.05, -.06), Offset(.9, -.04), Offset(.93, .9), Offset(-.04, .92)),
      Quad(Offset(-.05, .08), Offset(1.05, .1), Offset(1.06, .92), Offset(-.06, .9)),
      Quad(Offset(.1, -.05), Offset(.9, -.05), Offset(.93, 1.05), Offset(.07, 1.05)),
    ];
    for (final pose in poses) {
      for (final colour in [desk, bgr(135, 135, 135)]) {
        final found = findPage(photograph(drawPage(1000, 1414), pose, colour))!;
        for (var i = 0; i < 4; i++) {
          final p = pose.points[i];
          final visible = Offset(p.dx.clamp(0, 1), p.dy.clamp(0, 1));
          expect((found.points[i] - visible).distance, lessThan(.012));
        }
      }
    }
  });

  test('a letterhead on a page without background is not cut off', () {
    final page = drawPage(1000, 1414);
    cv.rectangle(page, cv.Rect(0, 0, 1000, 150), bgr(150, 90, 30), thickness: -1);
    expect(findPage(page), isNull);
  });

  test('a table on a page without background is not a page', () {
    expect(findPage(withTable(drawPage(1000, 1414))), isNull);
  });

  group('page screen', () {
    late Directory tmp;
    late Library lib;
    late String id;

    Future<void> open(WidgetTester t, Quad crop, {bool book = false}) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(360, 780);
      addTearDown(t.view.reset);
      tmp = Directory.systemTemp.createTempSync('boscanner');
      addTearDown(() => tmp.deleteSync(recursive: true));
      await t.runAsync(() async {
        lib = await Library.open(Directory('${tmp.path}/library'));
        final photo = saveJpeg(
          tmp,
          'photo',
          photograph(drawPage(1000, 1414), samplePose, desk),
        );
        id = (await lib.createDocument('x')).id;
        final p = await lib.preparePhoto(photo);
        // Two pages, for the widest toolbar.
        for (final q in [crop, crop]) {
          final own = book ? p : await lib.preparePhoto(photo);
          await lib.addPage(id, PreparedPhoto(own.original, own.edit.copyWith(quad: q)));
        }
      });
      await t.pumpWidget(
        MaterialApp(
          home: PageScreen(library: lib, docId: id, index: 0),
        ),
      );
    }

    Quad quad() => lib.document(id)!.pages.first.edit.quad;

    Future<void> until(WidgetTester t, bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await t.pump(const Duration(milliseconds: 40));
      }
      expect(done(), isTrue);
    }

    testWidgets('automatic crop removes the rim and can be undone', (t) async {
      const loose = Quad(
        Offset(.1, .07),
        Offset(.92, .09),
        Offset(.98, .94),
        Offset(.03, .91),
      );
      await open(t, loose);
      expect(
        t.getCenter(find.text('Tự động cắt')).dx,
        lessThan(t.getCenter(find.text('Cắt')).dx),
      );
      await t.tap(find.text('Tự động cắt'));
      await until(t, () => find.text('Hoàn tác').evaluate().isNotEmpty);
      expect(quad().distanceTo(samplePose), lessThan(.006));
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.text('Hoàn tác'));
      await until(t, () => quad().distanceTo(loose) == 0);
      await until(t, () => find.byType(LinearProgressIndicator).evaluate().isEmpty);

      await t.tap(find.text('Tự động cắt'));
      await until(t, () => quad().distanceTo(samplePose) < .006);
      await until(t, () => find.byType(LinearProgressIndicator).evaluate().isEmpty);
      await t.tap(find.text('Tự động cắt'));
      await until(
        t,
        () => find.text('Trang đã được cắt sát và thẳng rồi').evaluate().isNotEmpty,
      );
    });

    testWidgets('half of a book never grows back to the spread', (t) async {
      final half = samplePose.split(.5).$1;
      await open(t, half, book: true);
      await t.tap(find.text('Tự động cắt'));
      await until(t, () => find.byType(SnackBar).evaluate().isNotEmpty);
      expect(quad().distanceTo(half), lessThan(.02));
    });
  });
}
