import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:bo_scanner/imaging/detector.dart';
import 'package:bo_scanner/imaging/processor.dart';
import 'package:bo_scanner/imaging/quad.dart';
import 'package:bo_scanner/models/models.dart';
import 'package:dartcv4/dartcv.dart' as cv;
import 'package:flutter_test/flutter_test.dart';

import 'samples.dart';

void expectNear(Quad? found, Quad truth, [double tolerance = .015]) {
  expect(found, isNotNull);
  for (var i = 0; i < 4; i++) {
    expect(
      (found!.points[i] - truth.points[i]).distance,
      lessThan(tolerance),
      reason: 'corner $i: ${found.points[i]} vs ${truth.points[i]}',
    );
  }
}

void main() {
  late Directory dir;
  setUpAll(() {
    // Set SAMPLES_OUT to keep the images for a look.
    final out = Platform.environment['SAMPLES_OUT'];
    dir = out == null
        ? Directory.systemTemp.createTempSync('boscanner')
        : (Directory(out)..createSync(recursive: true));
  });
  tearDownAll(() {
    if (Platform.environment['SAMPLES_OUT'] == null) dir.deleteSync(recursive: true);
  });

  final desks = {
    'dark wood': bgr(40, 60, 90),
    'blue cloth': bgr(200, 120, 60),
    'light grey desk': bgr(190, 192, 195),
    'yellow desk as bright as paper': bgr(150, 225, 250),
  };
  desks.forEach((name, colour) {
    test('finds the page on: $name', () {
      expectNear(
        detectPage(photograph(drawPage(1000, 1414), samplePose, colour)),
        samplePose,
      );
    });
  });

  test('finds a tilted card', () {
    const pose = Quad(
      Offset(.25, .35),
      Offset(.78, .42),
      Offset(.74, .68),
      Offset(.21, .61),
    );
    expectNear(detectPage(photograph(drawPage(856, 540), pose, bgr(60, 60, 60))), pose);
  });

  test('reports nothing when there is no page', () {
    final empty = cv.Mat.fromScalar(1200, 900, cv.MatType.CV_8UC3, bgr(120, 120, 120));
    expect(detectPage(empty), isNull);
    final close = photograph(drawPage(1000, 1414), Quad.full, bgr(0, 0, 0));
    expect(detectPage(close), isNull);
  });

  test('finds a page that runs out of the photo on one side', () {
    const poses = [
      Quad(Offset(.12, .1), Offset(.88, .12), Offset(.95, 1.1), Offset(.05, 1.1)),
      Quad(Offset(-.1, .1), Offset(.88, .12), Offset(.9, .9), Offset(-.1, .88)),
    ];
    for (final desk in [bgr(40, 60, 90), bgr(190, 192, 195)]) {
      final below = detectPage(photograph(drawPage(1000, 1414), poses[0], desk));
      expectNear(
        below,
        const Quad(Offset(.12, .1), Offset(.88, .12), Offset(.943, 1), Offset(.057, 1)),
        .025,
      );
      final left = detectPage(photograph(drawPage(1000, 1414), poses[1], desk));
      expectNear(
        left,
        const Quad(Offset(0, .102), Offset(.88, .12), Offset(.9, .9), Offset(0, .882)),
        .025,
      );
    }
  });

  test('a blurred frame reads as less sharp', () async {
    final photo = photograph(drawPage(1000, 1414), samplePose, bgr(40, 60, 90));
    final gray = cv.cvtColor(photo, cv.COLOR_BGR2GRAY);
    Future<double> sharpness(cv.Mat m) async => (await readFrame(
      Uint8List.fromList(m.data),
      width: m.cols,
      height: m.rows,
      rowStride: m.cols,
      bytesPerPixel: 1,
    )).sharpness;
    final clear = await sharpness(gray);
    expect(await sharpness(cv.gaussianBlur(gray, (7, 7), 0)), lessThan(clear * .5));
  });

  test('camera frames: padded luminance and BGRA', () async {
    final photo = cv.resize(
      photograph(drawPage(1000, 1414), samplePose, bgr(40, 60, 90)),
      (960, 1280),
    );
    final gray = cv.cvtColor(photo, cv.COLOR_BGR2GRAY).data;
    const stride = 960 + 64;
    final luma = Uint8List(stride * 1280);
    for (var y = 0; y < 1280; y++) {
      luma.setRange(y * stride, y * stride + 960, gray, y * 960);
    }
    expectNear(
      (await readFrame(
        luma,
        width: 960,
        height: 1280,
        rowStride: stride,
        bytesPerPixel: 1,
      )).quad,
      samplePose,
    );
    final bgra = Uint8List.fromList(cv.cvtColor(photo, cv.COLOR_BGR2BGRA).data);
    expectNear(
      (await readFrame(
        bgra,
        width: 960,
        height: 1280,
        rowStride: 3840,
        bytesPerPixel: 4,
      )).quad,
      samplePose,
    );
  });

  test('every filter evens the light; page has the computed proportions', () async {
    final src = saveJpeg(
      dir,
      'photo',
      photograph(drawPage(1000, 1414), samplePose, bgr(40, 60, 90)),
    );
    for (final f in PageFilter.values) {
      final out = '${dir.path}/filter_${f.name}.jpg';
      await renderPage(
        RenderJob(
          source: src,
          image: out,
          thumb: '${dir.path}/thumb.jpg',
          edit: PageEdit(quad: samplePose, filter: f),
        ),
      );
      final m = cv.imread(out);
      final size = samplePose.scale(1500, 2000).paperSize(const Size(1500, 2000));
      expect(m.cols / m.rows, closeTo(size.aspectRatio, .01));
      // Blank paper in the brightest and in the most shaded corner.
      double paper(double x, double y) => cv
          .mean(
            cv.cvtColor(
              m.region(cv.Rect((m.cols * x).round(), (m.rows * y).round(), 30, 20)),
              cv.COLOR_BGR2GRAY,
            ),
          )
          .val1;
      final a = paper(.75, .03), b = paper(.75, .93);
      if (f == PageFilter.original) {
        expect(a - b, greaterThan(30), reason: 'the sample must really have a shadow');
      } else {
        expect((a - b).abs(), lessThan(f == PageFilter.lighten ? 25 : 6), reason: f.name);
        expect(b, greaterThan(f == PageFilter.lighten ? 200 : 245), reason: f.name);
      }
    }
  });

  test('magic keeps the stamp red and the text dark', () async {
    final src = saveJpeg(dir, 'flat', drawPage(1000, 1414));
    final out = '${dir.path}/magic_flat.jpg';
    await renderPage(
      RenderJob(
        source: src,
        image: out,
        thumb: '${dir.path}/t.jpg',
        edit: const PageEdit(quad: Quad.full, filter: PageFilter.magic),
      ),
    );
    final m = cv.imread(out);
    final stamp = cv.mean(m.region(cv.Rect(138, 1242, 4, 4)));
    expect(stamp.val3 - stamp.val1, greaterThan(120));
    final text = m.region(cv.Rect(50, 150, 300, 40));
    expect(cv.minMaxLoc(cv.cvtColor(text, cv.COLOR_BGR2GRAY)).$1, lessThan(40));
  });

  test('rotation swaps the sides', () async {
    final src = saveJpeg(dir, 'rot', drawPage(600, 900));
    final out = '${dir.path}/rot_out.jpg';
    await renderPage(
      RenderJob(
        source: src,
        image: out,
        thumb: '${dir.path}/t.jpg',
        edit: const PageEdit(quad: Quad.full, turns: 1),
      ),
    );
    final m = cv.imread(out);
    expect((m.cols, m.rows), (900, 600));
  });

  test('book is split at the gutter', () async {
    const pose = Quad(
      Offset(.06, .3),
      Offset(.95, .27),
      Offset(.93, .72),
      Offset(.08, .7),
    );
    final src = saveJpeg(
      dir,
      'book',
      photograph(drawPage(2000, 1300, gutter: true), pose, bgr(40, 60, 90)),
    );
    final (l, r) = await splitBook(src, pose);
    expect((l.tr - pose.project(.5, 0)).distance, lessThan(.015));
    expect((r.bl - pose.project(.5, 1)).distance, lessThan(.015));
  });

  test('ID sides end up on one 300 dpi A4 sheet', () async {
    final a = saveJpeg(dir, 'front', drawPage(856, 540));
    final bytes = await composeIdSheet([a, a]);
    File('${dir.path}/id_sheet.jpg').writeAsBytesSync(bytes);
    final m = cv.imdecode(bytes, cv.IMREAD_COLOR);
    expect((m.cols, m.rows), (2480, 3508));
  });

  test('import shrinks large photos and refuses garbage', () async {
    final src = saveJpeg(
      dir,
      'large',
      cv.Mat.fromScalar(3000, 5000, cv.MatType.CV_8UC3, bgr(9, 9, 9)),
    );
    await importPhoto(src, '${dir.path}/imported.jpg');
    expect(cv.imread('${dir.path}/imported.jpg').cols, maxPhotoSide);
    final bad = File('${dir.path}/bad.jpg')..writeAsStringSync('not an image');
    TestWidgetsFlutterBinding.ensureInitialized();
    await expectLater(
      importPhoto(bad.path, '${dir.path}/x.jpg'),
      throwsA(isA<ImageReadException>()),
    );
  });
}
