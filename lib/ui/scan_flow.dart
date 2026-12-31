import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/library.dart';
import '../imaging/quad.dart';
import '../models/models.dart';
import 'camera_screen.dart';
import 'common.dart';
import 'crop_screen.dart';
import 'document_screen.dart';

enum ScanMode {
  single('Đơn trang'),
  multi('Nhiều trang'),
  book('Sách'),
  idCard('Thẻ ID');

  const ScanMode(this.label);
  final String label;
}

/// Opens the camera, then files the shots into [docId] or a new document.
Future<void> scanWithCamera(
  BuildContext context,
  Library library, {
  String? folder,
  String? docId,
}) async {
  final result = await Navigator.of(context).push<CaptureResult>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => CameraScreen(
        initialMode: docId == null ? ScanMode.single : ScanMode.multi,
        autoCapture: library.autoCapture,
        onAutoCapture: library.setAutoCapture,
      ),
    ),
  );
  if (result == null || !context.mounted) return;
  await _store(
    context,
    library,
    result.paths,
    mode: result.mode,
    folder: folder,
    docId: docId,
    temporary: true,
    // The outline was already on show when an automatic shot was accepted.
    confirmCrop: !result.reviewed,
  );
}

Future<void> importFromGallery(
  BuildContext context,
  Library library, {
  String? folder,
  String? docId,
}) async {
  final List<XFile> picked;
  try {
    picked = await ImagePicker().pickMultiImage();
  } catch (_) {
    if (context.mounted) showMessage(context, 'Không mở được thư viện ảnh');
    return;
  }
  if (picked.isEmpty || !context.mounted) return;
  await _store(
    context,
    library,
    [for (final x in picked) x.path],
    mode: picked.length == 1 ? ScanMode.single : ScanMode.multi,
    folder: folder,
    docId: docId,
    announceCrop: true,
  );
}

Future<void> _store(
  BuildContext context,
  Library library,
  List<String> paths, {
  required ScanMode mode,
  String? folder,
  String? docId,
  bool temporary = false,
  bool confirmCrop = false,
  bool announceCrop = false,
}) async {
  var photos = <PreparedPhoto>[];
  var failed = 0;
  await withProgress(context, 'Đang nhận diện trang…', (report) async {
    for (final (i, path) in paths.indexed) {
      if (paths.length > 1) report('Đang nhận diện ảnh ${i + 1}/${paths.length}…');
      try {
        if (mode == ScanMode.book) {
          photos.addAll(await library.prepareBook(path));
        } else {
          photos.add(
            await library.preparePhoto(
              path,
              kind: mode == ScanMode.idCard ? PageKind.idCard : PageKind.document,
            ),
          );
        }
        if (temporary) File(path).delete().ignore();
      } catch (e) {
        // One bad photo must not lose the rest of the batch.
        debugPrint('Import failed: $e');
        failed++;
      }
    }
  });
  if (!context.mounted) return;

  // Detected pages are cut out without asking. The corners are only set by hand
  // after a manual shot, or when no page was found in a single photo.
  if (mode == ScanMode.single &&
      photos.length == 1 &&
      (confirmCrop || !photos.single.detected)) {
    final photo = photos.single;
    final quad = await Navigator.of(context).push<Quad>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imagePath: library.pathOf(photo.original),
          initial: photo.edit.quad,
        ),
      ),
    );
    if (quad == null) {
      await library.discardPhoto(photo);
      return;
    }
    photos = [PreparedPhoto(photo.original, photo.edit.copyWith(quad: quad))];
    if (!context.mounted) return;
  }
  if (photos.isEmpty) {
    showMessage(context, 'Không đọc được ảnh nào');
    return;
  }

  final cut = photos.where((x) => x.detected).length;
  final uncut = photos.where((x) => !x.detected).map((x) => x.original).toSet().length;
  final id =
      docId ?? (await library.createDocument(defaultDocumentName(), folder: folder)).id;
  if (!context.mounted) return;
  await withProgress(context, 'Đang xử lý…', (report) async {
    for (final (i, photo) in photos.indexed) {
      if (photos.length > 1) report('Đang xử lý trang ${i + 1}/${photos.length}…');
      try {
        await library.addPage(id, photo);
      } catch (e) {
        debugPrint('Processing failed: $e');
        failed++;
        await library.discardPhoto(photo);
      }
    }
  });
  if (docId == null && (library.document(id)?.pages.isEmpty ?? false)) {
    await library.deleteDocuments([id]);
    if (context.mounted) showMessage(context, 'Không xử lý được ảnh nào');
    return;
  }
  if (!context.mounted) return;
  final notes = [
    if (announceCrop && cut > 0) 'Đã tự động cắt $cut ảnh',
    if (failed > 0) '$failed ảnh không xử lý được',
    if (uncut > 0) '$uncut ảnh không tìm thấy viền trang nên được giữ nguyên',
  ];
  if (notes.isNotEmpty) showMessage(context, notes.join('. '));
  if (docId == null) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DocumentScreen(library: library, docId: id),
      ),
    );
  }
}
