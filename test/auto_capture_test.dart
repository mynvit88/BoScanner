import 'dart:io';

import 'package:bo_scanner/imaging/auto_capture.dart';
import 'package:bo_scanner/imaging/quad.dart';
import 'package:bo_scanner/ui/review_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'samples.dart';

const page = Quad(Offset(.1, .1), Offset(.9, .1), Offset(.9, .9), Offset(.1, .9));

Quad moved(Quad q, double dx) {
  final p = [for (final o in q.points) o + Offset(dx, 0)];
  return Quad(p[0], p[1], p[2], p[3]);
}

void main() {
  late AutoCapture auto;
  late int ms;
  setUp(() {
    auto = AutoCapture();
    ms = 0;
  });

  CaptureAdvice see(Quad? q, {double sharpness = 100, double light = 150}) => auto.add(
    FrameReading(quad: q, sharpness: sharpness, light: light),
    now: Duration(milliseconds: ms += 200),
    frame: const Size(1080, 1440),
  );

  /// Frames until the shot, or null when there is none.
  int? shotAfter(Quad? Function(int i) view, {int limit = 40}) {
    for (var i = 1; i <= limit; i++) {
      if (see(view(i)) == CaptureAdvice.shoot) return i;
    }
    return null;
  }

  test('shoots once the page is held still', () {
    expect(shotAfter((_) => page), inInclusiveRange(4, 8));
  });

  test('a lost frame does not start the wait again', () {
    expect(shotAfter((i) => i == 3 ? null : page), inInclusiveRange(4, 8));
  });

  test('never shoots while moving', () {
    expect(shotAfter((i) => moved(page, i.isEven ? .04 : 0)), isNull);
  });

  test('says what is wrong with the view', () {
    expect(see(null), CaptureAdvice.searching);
    expect(see(page, light: 20), CaptureAdvice.dark);
    expect(see(moved(page, .095)), CaptureAdvice.cutOff);
    const far = Quad(Offset(.4, .4), Offset(.6, .4), Offset(.6, .6), Offset(.4, .6));
    expect(see(far), CaptureAdvice.closer);
    const slanted = Quad(
      Offset(.25, .1),
      Offset(.75, .1),
      Offset(.95, .9),
      Offset(.05, .9),
    );
    expect(see(slanted), CaptureAdvice.tilted);
  });

  test('waits for the focus to come back, but not forever', () {
    for (var i = 0; i < 4; i++) {
      see(page);
    }
    expect(see(page, sharpness: 40), CaptureAdvice.steady);
    expect(see(page, sharpness: 40), CaptureAdvice.steady);
    expect(see(page, sharpness: 95), CaptureAdvice.shoot);

    see(page);
    var frames = 0;
    while (see(page, sharpness: 40) != CaptureAdvice.shoot) {
      expect(++frames, lessThan(20));
    }
    expect(frames, greaterThan(8));
  });

  test('does not take the same page twice', () {
    auto.waitForNextPage();
    expect(shotAfter((_) => page), isNull);
    for (var i = 0; i < 3; i++) {
      see(null);
    }
    expect(shotAfter((_) => page), isNotNull);
  });

  test('a page turned in the plane is still straight on', () {
    const turned = Quad(Offset(30, 0), Offset(130, 30), Offset(100, 130), Offset(0, 100));
    expect(turned.isFrontal, isTrue);
  });

  for (final (button, answer) in [('Dùng ảnh này', true), ('Chụp lại', false)]) {
    testWidgets('review: $button', (t) async {
      final dir = Directory.systemTemp.createTempSync('boscanner');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = saveJpeg(dir, 'shot', drawPage(300, 400));
      bool? result;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () async => result = await Navigator.of(c).push<bool>(
                MaterialPageRoute(
                  builder: (_) =>
                      ReviewScreen(imagePath: path, detect: (_) async => page),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('Chỉ phần trong khung được giữ lại'), findsOneWidget);
      await t.tap(find.text(button));
      await t.pumpAndSettle();
      expect(result, answer);
    });
  }
}
