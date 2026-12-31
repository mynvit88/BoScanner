import 'dart:io';
import 'dart:math';

import 'package:bo_scanner/data/library.dart';
import 'package:bo_scanner/imaging/deskew.dart';
import 'package:bo_scanner/models/models.dart';
import 'package:dartcv4/dartcv.dart' as cv;
import 'package:flutter_test/flutter_test.dart';

import 'samples.dart';

void main() {
  test('measures the slant of upright and sideways text', () {
    final page = drawPage(1000, 1414);
    for (final p in [page, cv.rotate(page, cv.ROTATE_90_CLOCKWISE)]) {
      expect(measureSkew(p), 0);
      for (final a in [-11.0, -2.5, .6, 7.0]) {
        // Straightening by the opposite angle slants the page.
        expect(measureSkew(straighten(p, -a)), closeTo(a, .15));
      }
    }
  });

  test('leaves pages without text alone', () {
    final blank = cv.Mat.fromScalar(1400, 1000, cv.MatType.CV_8UC3, bgr(240, 240, 240));
    expect(measureSkew(blank), 0);
    for (var seed = 0; seed < 12; seed++) {
      final r = Random(seed);
      final drawing = blank.clone();
      for (var i = 0; i < 60; i++) {
        cv.circle(
          drawing,
          cv.Point(r.nextInt(1000), r.nextInt(1400)),
          5 + r.nextInt(60),
          bgr(r.nextInt(255), r.nextInt(255), r.nextInt(255)),
          thickness: -1,
        );
      }
      expect(measureSkew(drawing), 0, reason: 'seed $seed');
    }
  });

  group('library', () {
    late Directory tmp;
    late Library lib;
    late String photo;
    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('boscanner');
      lib = await Library.open(Directory('${tmp.path}/library'));
      // Printed 2 degrees askew on a sheet that itself lies in perspective.
      final page = straighten(drawPage(1000, 1414), -2);
      photo = saveJpeg(tmp, 'photo', photograph(page, samplePose, bgr(40, 60, 90)));
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    double left(ScanPage p) => measureSkew(cv.imread(lib.pathOf(p.image)));

    test('new pages come out with level text', () async {
      final d = await lib.createDocument('x');
      final page = (await lib.addPage(d.id, await lib.preparePhoto(photo)))!;
      expect(page.edit.skew.abs(), greaterThan(1));
      expect(left(page), closeTo(0, .15));
      // Nothing is left to improve, so the page does not creep.
      final again = await lib.findCrop(page);
      expect(again.found, isTrue);
      expect(again.edit.quad, same(page.edit.quad));
      expect(again.edit.skew, closeTo(page.edit.skew, .05));
    });

    test('ID cards keep to their edges', () async {
      final d = await lib.createDocument('x');
      final card = await lib.preparePhoto(photo, kind: PageKind.idCard);
      expect((await lib.addPage(d.id, card))!.edit.skew, 0);
    });

    test('pages saved before straightening existed still load', () {
      final old = const PageEdit(quad: samplePose, turns: 1).toJson()..remove('skew');
      expect(PageEdit.fromJson(old).skew, 0);
    });
  });
}
