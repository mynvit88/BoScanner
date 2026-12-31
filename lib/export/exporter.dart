import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../imaging/processor.dart';
import '../models/models.dart';

enum ExportFormat { pdf, jpg }

enum PaperSize {
  a4('A4'),
  letter('Letter'),
  fit('Vừa khít ảnh');

  const PaperSize(this.label);
  final String label;
}

enum ExportQuality {
  high('Cao', maxPhotoSide, 90),
  medium('Vừa', 2200, 80),
  small('Nhẹ', 1500, 65);

  const ExportQuality(this.label, this.maxSide, this.jpeg);
  final String label;
  final int maxSide, jpeg;
}

/// What the export sheet starts with and what quick sharing uses.
const defaultFormat = ExportFormat.pdf;
const defaultPaper = PaperSize.a4;
const defaultQuality = ExportQuality.high;

/// Makes a document name safe to use as a file name on any system.
String safeFileName(String name) {
  var s = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '-')
      .trim()
      .replaceAll(RegExp(r'^\.+|\.+$'), '');
  // File systems limit names to 255 bytes; Vietnamese letters take up to 3.
  if (s.runes.length > 80) s = String.fromCharCodes(s.runes.take(80)).trim();
  return s.isEmpty ? 'Scan' : s;
}

/// [name], or "name (2)" and so on when it is already [taken]. Upper and lower
/// case count as equal, as on most file systems.
String uniqueName(String name, Iterable<String> taken) {
  final used = {for (final t in taken) t.toLowerCase()};
  var out = name;
  for (var i = 2; used.contains(out.toLowerCase()); i++) {
    out = '$name ($i)';
  }
  return out;
}

/// Groups pages into sheets: neighbouring ID card sides go together in pairs.
List<List<ScanPage>> sheetsOf(List<ScanPage> pages) {
  final out = <List<ScanPage>>[];
  for (final page in pages) {
    final last = out.lastOrNull;
    if (page.edit.kind == PageKind.idCard &&
        last != null &&
        last.length == 1 &&
        last.first.edit.kind == PageKind.idCard) {
      last.add(page);
    } else {
      out.add([page]);
    }
  }
  return out;
}

class Exporter {
  const Exporter(this.pathOf);

  /// Resolves a library file name to a path.
  final String Function(String) pathOf;

  Future<Uint8List> _sheet(List<ScanPage> pages, ExportQuality q) {
    if (pages.first.edit.kind == PageKind.idCard) {
      return composeIdSheet([for (final x in pages) pathOf(x.image)], quality: q.jpeg);
    }
    return encodePage(pathOf(pages.first.image), maxSide: q.maxSide, quality: q.jpeg);
  }

  Future<File> pdf(
    ScanDocument doc,
    Directory outDir, {
    PaperSize paper = defaultPaper,
    ExportQuality quality = defaultQuality,
    String? fileName,
  }) async {
    final images = <(Uint8List, bool)>[];
    for (final s in sheetsOf(doc.pages)) {
      images.add((await _sheet(s, quality), s.first.edit.kind == PageKind.idCard));
    }
    final title = doc.name;
    final target = File(p.join(outDir.path, '${fileName ?? safeFileName(doc.name)}.pdf'));
    final path = target.path;
    await Isolate.run(() async {
      final bytes = await _buildPdf(images, title, paper);
      File(path).writeAsBytesSync(bytes, flush: true);
    });
    return target;
  }

  Future<List<File>> jpgs(
    ScanDocument doc,
    Directory outDir, {
    ExportQuality quality = defaultQuality,
    String? fileName,
  }) async {
    final sheets = sheetsOf(doc.pages);
    final base = fileName ?? safeFileName(doc.name);
    final digits = '${sheets.length}'.length;
    final files = <File>[];
    for (var i = 0; i < sheets.length; i++) {
      final suffix = sheets.length == 1 ? '' : '_${'${i + 1}'.padLeft(digits, '0')}';
      final f = File(p.join(outDir.path, '$base$suffix.jpg'));
      await f.writeAsBytes(await _sheet(sheets[i], quality), flush: true);
      files.add(f);
    }
    return files;
  }
}

Future<Uint8List> _buildPdf(
  List<(Uint8List, bool)> images,
  String title,
  PaperSize paper,
) {
  final doc = pw.Document(title: title, creator: 'BoScanner');
  for (final (bytes, isCard) in images) {
    final image = pw.MemoryImage(bytes);
    final w = image.width!.toDouble(), h = image.height!.toDouble();
    // ID sheets are real-size A4 whatever paper was chosen.
    var format = isCard
        ? PdfPageFormat.a4
        : switch (paper) {
            PaperSize.a4 => PdfPageFormat.a4,
            PaperSize.letter => PdfPageFormat.letter,
            // The long side matches A4 so pages have a sensible print size.
            PaperSize.fit =>
              w > h
                  ? PdfPageFormat(
                      PdfPageFormat.a4.height,
                      PdfPageFormat.a4.height * h / w,
                    )
                  : PdfPageFormat(
                      PdfPageFormat.a4.height * w / h,
                      PdfPageFormat.a4.height,
                    ),
          };
    if (paper != PaperSize.fit && w > h) format = format.landscape;
    doc.addPage(
      pw.Page(
        pageFormat: format.copyWith(
          marginTop: 0,
          marginBottom: 0,
          marginLeft: 0,
          marginRight: 0,
        ),
        build: (_) => pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
      ),
    );
  }
  return doc.save();
}
