import 'dart:convert';
import 'dart:io';

import 'package:bo_scanner/data/library.dart';
import 'package:bo_scanner/export/exporter.dart';
import 'package:bo_scanner/models/models.dart';
import 'package:dartcv4/dartcv.dart' as cv;
import 'package:flutter_test/flutter_test.dart';

import 'samples.dart';

void main() {
  late Directory tmp;
  late Library lib;
  late String photo;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('boscanner');
    lib = await Library.open(Directory('${tmp.path}/library'));
    photo = saveJpeg(
      tmp,
      'photo',
      photograph(drawPage(500, 707), samplePose, bgr(40, 60, 90), w: 600, h: 800),
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  int images() => lib.root.listSync().where((f) => f.path.endsWith('.jpg')).length;

  Future<ScanDocument> scan(String name, {String? folder, int pages = 1}) async {
    final d = await lib.createDocument(name, folder: folder);
    for (var i = 0; i < pages; i++) {
      await lib.addPage(d.id, await lib.preparePhoto(photo));
    }
    return d;
  }

  test('folders, documents and pages survive a restart', () async {
    final f = await lib.createFolder('Hợp đồng');
    final sub = await lib.createFolder('2026', parent: f.id);
    final d = await scan('Bản 1', folder: sub.id, pages: 2);
    final again = await Library.open(lib.root);
    expect(again.trail(sub.id).map((x) => x.name), ['Hợp đồng', '2026']);
    expect(again.countIn(f.id), 1);
    expect(again.document(d.id)!.toJson(), d.toJson());
    expect(images(), 6);
  });

  test('new pages start with the original colours, cut to the page', () async {
    final x = await lib.preparePhoto(photo);
    expect(x.edit.filter, PageFilter.original);
    expect(x.detected, isTrue);
    expect(x.edit.quad.area, closeTo(samplePose.area, .02));
    final blank = cv.Mat.fromScalar(800, 600, cv.MatType.CV_8UC3, bgr(120, 120, 120));
    expect((await lib.preparePhoto(saveJpeg(tmp, 'blank', blank))).detected, isFalse);
  });

  test('automatic capture is remembered; older indexes lack it', () async {
    expect(lib.autoCapture, isFalse);
    await lib.setAutoCapture(true);
    expect((await Library.open(lib.root)).autoCapture, isTrue);
    final index = File('${lib.root.path}/index.json');
    final old = jsonDecode(index.readAsStringSync()) as Map<String, dynamic>
      ..remove('autoCapture');
    index.writeAsStringSync(jsonEncode(old));
    expect((await Library.open(lib.root)).autoCapture, isFalse);
    expect(lib.root.listSync().any((f) => f.path.contains('damaged')), isFalse);
  });

  test('a damaged index falls back to the previous one', () async {
    await lib.createFolder('A');
    await lib.createFolder('B');
    File('${lib.root.path}/index.json').writeAsStringSync('{broken');
    final again = await Library.open(lib.root);
    expect(again.foldersIn(null).map((f) => f.name), ['A']);
    expect(lib.root.listSync().any((f) => f.path.contains('damaged')), isTrue);
  });

  test('quick edits all count and leave no files behind', () async {
    final d = await scan('x');
    final id = d.pages.single.id;
    await Future.wait([
      for (var i = 0; i < 3; i++)
        lib.editPage(d.id, id, (e) => e.copyWith(turns: e.turns + 1)),
      lib.editPage(d.id, id, (e) => e.copyWith(filter: PageFilter.bw)),
    ]);
    expect(d.pages.single.edit.turns, 3);
    expect(d.pages.single.edit.filter, PageFilter.bw);
    expect(images(), 3);
  });

  test('book halves share a photo until both are deleted', () async {
    final d = await lib.createDocument('sách');
    for (final x in await lib.prepareBook(photo)) {
      await lib.addPage(d.id, x);
    }
    expect(images(), 5);
    await lib.deletePage(d.id, d.pages.first.id);
    expect(images(), 3);
    await lib.deletePage(d.id, d.pages.first.id);
    expect(images(), 0);
  });

  test('merge, reorder, move and recursive delete', () async {
    final f = await lib.createFolder('F');
    final a = await scan('a', pages: 2), b = await scan('b');
    final ids = [...a.pages, ...b.pages].map((p) => p.id).toList();
    await lib.mergeDocuments([a.id, b.id]);
    expect(a.pages.map((p) => p.id), ids);
    expect(lib.document(b.id), isNull);
    await lib.movePage(a.id, 0, 2);
    expect(a.pages.map((p) => p.id), [ids[1], ids[2], ids[0]]);
    await lib.moveDocuments([a.id], f.id);
    await lib.deleteFolder(f.id);
    expect(lib.isEmpty, isTrue);
    expect(images(), 0);
  });

  test('exports PDF and JPG; ID sides share a sheet', () async {
    final d = await scan('Hóa đơn 1/2', pages: 2);
    for (var i = 0; i < 2; i++) {
      await lib.addPage(d.id, await lib.preparePhoto(photo, kind: PageKind.idCard));
    }
    final out = Exporter(lib.pathOf);
    final pdf = await out.pdf(d, tmp);
    expect(pdf.path, endsWith('Hóa đơn 1-2.pdf'));
    final text = latin1.decode(pdf.readAsBytesSync());
    expect(text, startsWith('%PDF'));
    expect('/DCTDecode'.allMatches(text).length, 3);
    final jpgs = await out.jpgs(d, tmp);
    expect(jpgs.map((f) => f.uri.pathSegments.last), [
      'Hóa đơn 1-2_1.jpg',
      'Hóa đơn 1-2_2.jpg',
      'Hóa đơn 1-2_3.jpg',
    ]);
    expect(cv.imread(jpgs.last.path).cols, 2480);
    final keep = Platform.environment['SAMPLES_OUT'];
    if (keep != null) pdf.copySync('$keep/export.pdf');
  });

  test('file names are safe', () {
    expect(safeFileName('a/b:c?'), 'a-b-c-');
    expect(safeFileName('..'), 'Scan');
    expect(utf8.encode(safeFileName('ộ' * 200)).length, lessThan(250));
  });
}
