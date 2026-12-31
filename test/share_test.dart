import 'dart:io';

import 'package:bo_scanner/data/library.dart';
import 'package:bo_scanner/export/exporter.dart';
import 'package:bo_scanner/ui/common.dart';
import 'package:bo_scanner/ui/document_screen.dart';
import 'package:bo_scanner/ui/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'samples.dart';

void main() {
  late Directory tmp;
  late Library lib;
  Map<Object?, Object?>? shared;
  setUp(() => shared = null);

  /// Opens a library with one page in each of [names] on a narrow phone, where
  /// an overflow fails the test.
  Future<List<String>> start(WidgetTester t, List<String> names) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 780);
    addTearDown(t.view.reset);
    tmp = Directory.systemTemp.createTempSync('boscanner');
    addTearDown(() => tmp.deleteSync(recursive: true));
    t.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => tmp.path,
      )
      ..setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), (
        call,
      ) async {
        shared = call.arguments as Map;
        return 'done';
      });
    final ids = <String>[];
    await t.runAsync(() async {
      lib = await Library.open(Directory('${tmp.path}/library'));
      final photo = saveJpeg(tmp, 'photo', drawPage(500, 707));
      for (final name in names) {
        final d = await lib.createDocument(name);
        await lib.addPage(d.id, await lib.preparePhoto(photo));
        ids.add(d.id);
      }
    });
    return ids;
  }

  Future<void> until(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue);
  }

  List<String> files() => [
    for (final f in shared!['paths']! as List) (f as String).split('/').last,
  ];

  testWidgets('a named document is shared as PDF with one tap', (t) async {
    final ids = await start(t, ['Hóa đơn']);
    await t.pumpWidget(
      MaterialApp(
        home: DocumentScreen(library: lib, docId: ids[0]),
      ),
    );
    expect(find.text('Xuất PDF / JPG'), findsOneWidget);
    await t.tap(find.text('Chia sẻ'));
    await until(t, () => shared != null);
    expect(files(), ['Hóa đơn.pdf']);
    expect(shared!['mimeTypes'], ['application/pdf']);
  });

  testWidgets('several documents are named and shared from the home screen', (t) async {
    final ids = await start(t, [
      'Scan 2026-12-31 09.59',
      'Scan 2026-12-31 10.05',
      'Hợp đồng A',
      'hợp đồng a',
    ]);
    await t.pumpWidget(MaterialApp(home: HomeScreen(library: lib)));
    await t.longPress(find.text('Scan 2026-12-31 09.59'));
    await t.pump();
    for (final name in ['Scan 2026-12-31 10.05', 'Hợp đồng A', 'hợp đồng a']) {
      await t.tap(find.text(name));
      await t.pump();
    }
    await t.tap(find.text('Chia sẻ (4)'));
    await t.pumpAndSettle();
    // Only the two automatic names are asked for.
    expect(find.byType(TextField), findsNWidgets(2));
    await t.tap(find.text('Hóa đơn').first);
    await t.tap(find.text('Hóa đơn').last);
    await t.pump();
    await t.tap(find.text('Tiếp tục chia sẻ'));
    await until(t, () => shared != null);
    final day = formatDay(DateTime.now());
    expect(files(), [
      'Hóa đơn $day.pdf',
      'Hóa đơn $day (2).pdf',
      'Hợp đồng A.pdf',
      'hợp đồng a (2).pdf',
    ]);
    expect(lib.document(ids[0])!.name, 'Hóa đơn $day');
    await until(t, () => find.text('Quét').evaluate().isNotEmpty);
  });

  testWidgets('backing out sends nothing; an empty field keeps the name', (t) async {
    final ids = await start(t, ['Scan 2026-12-31 09.59']);
    await t.pumpWidget(MaterialApp(home: HomeScreen(library: lib)));
    await t.tap(find.byTooltip('Chia sẻ'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(180, 20));
    await t.pumpAndSettle();
    expect(find.text('Tiếp tục chia sẻ'), findsNothing);
    expect(shared, isNull);

    await t.tap(find.byTooltip('Chia sẻ'));
    await t.pumpAndSettle();
    await t.tap(find.text('Tiếp tục chia sẻ'));
    await until(t, () => shared != null);
    expect(files(), ['Scan 2026-12-31 09.59.pdf']);
    expect(lib.document(ids[0])!.name, 'Scan 2026-12-31 09.59');
  });

  test('automatic names are recognised and names made unique', () {
    expect(isDefaultName(defaultDocumentName()), isTrue);
    expect(isDefaultName('Scan hợp đồng'), isFalse);
    expect(uniqueName('A', ['a', 'A (2)']), 'A (3)');
  });
}
