import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/library.dart';
import '../export/exporter.dart';
import '../models/models.dart';
import 'common.dart';
import 'name_sheet.dart';

Future<void> showExportSheet(BuildContext context, Library library, ScanDocument doc) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _ExportSheet(library: library, doc: doc),
    );

/// Shares [docs] right away, one file each, with the default export settings.
/// Automatic names can be replaced first. [context] should belong to the button,
/// where iPad anchors the popover. Returns false when nothing was sent.
Future<bool> shareDocuments(
  BuildContext context,
  Library library,
  List<ScanDocument> docs,
) async {
  final origin = _rectOf(context);
  final full = docs.where((d) => d.pages.isNotEmpty).toList();
  if (full.isEmpty) {
    showMessage(context, 'Tài liệu chưa có trang nào để gửi');
    return false;
  }
  try {
    if (!await nameBeforeSharing(context, library, full) || !context.mounted) {
      return false;
    }
    final files = await withProgress(
      context,
      'Đang chuẩn bị file…',
      (report) => _export(library, full, report: report),
    );
    final result = await _shareFiles(files, defaultFormat, origin);
    return result.status != ShareResultStatus.dismissed;
  } catch (e) {
    debugPrint('Sharing failed: $e');
    if (context.mounted) showMessage(context, 'Chia sẻ không thành công.');
    return false;
  }
}

Future<List<File>> _export(
  Library library,
  List<ScanDocument> docs, {
  ExportFormat format = defaultFormat,
  PaperSize paper = defaultPaper,
  ExportQuality quality = defaultQuality,
  void Function(String)? report,
}) async {
  final dir = Directory(p.join((await getTemporaryDirectory()).path, 'export'));
  // Leftovers of earlier exports are no longer needed.
  if (await dir.exists()) await dir.delete(recursive: true);
  await dir.create(recursive: true);
  final out = Exporter(library.pathOf);
  final files = <File>[];
  final names = <String>{};
  for (final (i, doc) in docs.indexed) {
    if (docs.length > 1) report?.call('Đang chuẩn bị file ${i + 1}/${docs.length}…');
    final name = uniqueName(safeFileName(doc.name), names);
    names.add(name);
    if (format == ExportFormat.pdf) {
      files.add(await out.pdf(doc, dir, paper: paper, quality: quality, fileName: name));
    } else {
      files.addAll(await out.jpgs(doc, dir, quality: quality, fileName: name));
    }
  }
  return files;
}

/// iPad anchors the share popover to this rectangle.
Rect? _rectOf(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  return box == null ? null : box.localToGlobal(Offset.zero) & box.size;
}

Future<ShareResult> _shareFiles(List<File> files, ExportFormat format, Rect? origin) =>
    SharePlus.instance.share(
      ShareParams(
        files: [
          for (final f in files)
            XFile(
              f.path,
              mimeType: format == ExportFormat.pdf ? 'application/pdf' : 'image/jpeg',
            ),
        ],
        sharePositionOrigin: origin,
      ),
    );

class _ExportSheet extends StatefulWidget {
  const _ExportSheet({required this.library, required this.doc});
  final Library library;
  final ScanDocument doc;
  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  var _format = defaultFormat;
  var _paper = defaultPaper;
  var _quality = defaultQuality;

  Future<List<File>> _build() => _export(
    widget.library,
    [widget.doc],
    format: _format,
    paper: _paper,
    quality: _quality,
  );

  Future<void> _run(Future<String?> Function(List<File>) deliver) async {
    try {
      final files = await withProgress(context, 'Đang xuất file…', (_) => _build());
      final message = await deliver(files);
      if (!mounted || message == null) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text(message)));
    } on GalException catch (e) {
      if (!mounted) return;
      _fail(
        e.type == GalExceptionType.permissionDenied
            ? 'Chưa có quyền lưu vào thư viện ảnh. Hãy bật trong Cài đặt.'
            : 'Không lưu được ảnh vào thư viện.',
      );
    } catch (e) {
      debugPrint('Export failed: $e');
      if (mounted) _fail('Xuất file không thành công.');
    }
  }

  // A snack bar would be hidden behind this sheet.
  void _fail(String text) => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      content: Text(text),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Đóng'))],
    ),
  );

  Future<void> _share() async {
    final origin = _rectOf(context);
    if (!await nameBeforeSharing(context, widget.library, [widget.doc])) return;
    if (!mounted) return;
    return _run((files) async {
      await _shareFiles(files, _format, origin);
      return null;
    });
  }

  Future<void> _save() => _run((files) async {
    if (_format == ExportFormat.pdf) {
      final uri = await FilePicker.saveFile(
        fileName: p.basename(files.single.path),
        bytes: await files.single.readAsBytes(),
        mimeType: 'application/pdf',
      );
      return uri == null ? null : 'Đã lưu file PDF';
    }
    if (!await Gal.hasPermission()) await Gal.requestPermission();
    for (final f in files) {
      await Gal.putImage(f.path);
    }
    return 'Đã lưu ${files.length} ảnh vào thư viện';
  });

  @override
  Widget build(BuildContext context) {
    final pdf = _format == ExportFormat.pdf;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Xuất tài liệu', style: Theme.of(context).textTheme.titleLarge),
            _section('Định dạng'),
            SegmentedButton(
              segments: const [
                ButtonSegment(
                  value: ExportFormat.pdf,
                  label: Text('PDF'),
                  icon: Icon(Icons.picture_as_pdf_outlined),
                ),
                ButtonSegment(
                  value: ExportFormat.jpg,
                  label: Text('JPG'),
                  icon: Icon(Icons.image_outlined),
                ),
              ],
              selected: {_format},
              onSelectionChanged: (v) => setState(() => _format = v.first),
            ),
            if (pdf) ...[
              _section('Khổ giấy'),
              _choices(PaperSize.values, _paper, (v) => v.label, (v) => _paper = v),
            ],
            _section('Chất lượng'),
            _choices(ExportQuality.values, _quality, (v) => v.label, (v) => _quality = v),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _save,
                    icon: const Icon(Icons.save_alt),
                    label: Text(pdf ? 'Lưu file' : 'Lưu vào ảnh'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _share,
                    icon: const Icon(Icons.ios_share),
                    label: const Text('Chia sẻ'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.labelLarge),
  );

  Widget _choices<T>(
    List<T> values,
    T current,
    String Function(T) label,
    void Function(T) set,
  ) => Wrap(
    spacing: 8,
    children: [
      for (final v in values)
        ChoiceChip(
          label: Text(label(v)),
          selected: v == current,
          onSelected: (_) => setState(() => set(v)),
        ),
    ],
  );
}
