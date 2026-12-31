import 'dart:io';

import 'package:bo_scanner/data/library.dart';
import 'package:bo_scanner/export/exporter.dart';
import 'package:bo_scanner/imaging/quad.dart';
import 'package:bo_scanner/main.dart';
import 'package:bo_scanner/models/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/samples.dart';

/// Runs the real app on a device, with generated photos in place of the camera.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('organise, edit and export', (t) async {
    final tmp = Directory.systemTemp.createTempSync('boscanner');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final lib = await Library.open(Directory('${tmp.path}/library'));
    final photo = saveJpeg(
      tmp,
      'photo',
      photograph(drawPage(1000, 1414), samplePose, bgr(40, 60, 90)),
    );
    final doc = await lib.createDocument('Hóa đơn tháng 12');
    for (var i = 0; i < 3; i++) {
      await lib.addPage(doc.id, await lib.preparePhoto(photo));
    }

    // Image work happens on other isolates, so real time has to pass.
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(done(), isTrue);
    }

    Future<void> pause() async {
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.pumpWidget(BoScannerApp(library: lib));
    await pause();

    await t.tap(find.byTooltip('Thư mục mới'));
    await pause();
    await t.enterText(find.byType(TextField), 'Công ty');
    await t.pump();
    await t.tap(find.text('Tạo'));
    await until(() => lib.foldersIn(null).length == 1);
    await pause();

    await t.longPress(find.text('Hóa đơn tháng 12'));
    await pause();
    await t.tap(find.byTooltip('Chuyển thư mục'));
    await pause();
    await t.tap(find.text('Công ty').last);
    await until(() => doc.folderId != null);
    await pause();
    await t.tap(find.text('Công ty'));
    await pause();
    await t.tap(find.text('Hóa đơn tháng 12'));
    await pause();

    await t.tap(find.text('1'));
    await pause();
    await t.tap(find.text('Đen trắng'));
    await until(() => doc.pages.first.edit.filter == PageFilter.bw);
    await t.tap(find.text('Xoay phải'));
    await until(() => doc.pages.first.edit.turns == 1);
    await pause();

    await t.tap(find.text('Cắt'));
    await until(() => find.text('Toàn ảnh').evaluate().isNotEmpty);
    await pause();
    await t.tap(find.text('Toàn ảnh'));
    await pause();
    await t.tap(find.text('Tiếp tục'));
    await until(() => doc.pages.first.edit.quad.area == Quad.full.area);
    await pause();
    await t.tap(find.byType(BackButton));
    await pause();

    await t.tap(find.text('Xuất PDF / JPG'));
    await pause();
    expect(find.text('Lưu file'), findsOneWidget);
    await t.tap(find.text('JPG'));
    await pause();
    expect(find.text('Lưu vào ảnh'), findsOneWidget);

    final pdf = await Exporter(lib.pathOf).pdf(doc, tmp);
    expect(pdf.lengthSync(), greaterThan(50000));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('camera screen opens or explains why not', (t) async {
    final tmp = Directory.systemTemp.createTempSync('boscanner');
    addTearDown(() => tmp.deleteSync(recursive: true));
    await t.pumpWidget(BoScannerApp(library: await Library.open(tmp)));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Quét'));
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Thẻ ID'), findsOneWidget);
    await t.tap(find.byTooltip('Đóng'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Quét'), findsOneWidget);
  });
}
