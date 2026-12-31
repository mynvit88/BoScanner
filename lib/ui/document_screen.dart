import 'dart:io';

import 'package:flutter/material.dart';

import '../data/library.dart';
import '../models/models.dart';
import 'common.dart';
import 'export_sheet.dart';
import 'page_screen.dart';
import 'scan_flow.dart';

/// The pages of one document. Long-press and drag to reorder.
class DocumentScreen extends StatelessWidget {
  const DocumentScreen({super.key, required this.library, required this.docId});
  final Library library;
  final String docId;

  // Two labelled buttons and two icons have to fit a narrow phone.
  static const _compact = ButtonStyle(
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
  );

  Future<void> _rename(BuildContext context, ScanDocument doc) async {
    final name = await askName(
      context,
      title: 'Đổi tên',
      action: 'Lưu',
      initial: doc.name,
    );
    if (name != null) await library.renameDocument(docId, name);
  }

  Future<void> _delete(BuildContext context, ScanDocument doc) async {
    final ok = await confirm(
      context,
      title: 'Xóa tài liệu?',
      message: '"${doc.name}" gồm ${doc.pages.length} trang sẽ bị xóa hẳn.',
      action: 'Xóa',
    );
    if (!ok || !context.mounted) return;
    Navigator.pop(context);
    await library.deleteDocuments([docId]);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final doc = library.document(docId);
      if (doc == null) return const Scaffold();
      return Scaffold(
        appBar: AppBar(
          title: InkWell(
            onTap: () => _rename(context, doc),
            child: Text(doc.name, overflow: TextOverflow.ellipsis),
          ),
          actions: [
            PopupMenuButton<VoidCallback>(
              onSelected: (f) => f(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: () => _rename(context, doc),
                  child: const Text('Đổi tên'),
                ),
                PopupMenuItem(
                  value: () async {
                    final to = await pickFolder(context, library);
                    if (to != null) await library.moveDocuments([docId], to.id);
                  },
                  child: const Text('Chuyển thư mục'),
                ),
                PopupMenuItem(
                  value: () => _delete(context, doc),
                  child: const Text('Xóa'),
                ),
              ],
            ),
          ],
        ),
        body: doc.pages.isEmpty
            ? const Center(child: Text('Chưa có trang nào'))
            : GridView.builder(
                padding: const EdgeInsets.all(16),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 220,
                  childAspectRatio: .7,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                ),
                itemCount: doc.pages.length,
                itemBuilder: (context, i) => _tile(context, doc, i),
              ),
        bottomNavigationBar: BottomAppBar(
          child: Row(
            children: [
              IconButton(
                tooltip: 'Chụp thêm trang',
                icon: const Icon(Icons.add_a_photo_outlined),
                onPressed: () => scanWithCamera(context, library, docId: docId),
              ),
              IconButton(
                tooltip: 'Thêm từ thư viện ảnh',
                icon: const Icon(Icons.add_photo_alternate_outlined),
                onPressed: () => importFromGallery(context, library, docId: docId),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Flexible(
                      child: OutlinedButton(
                        style: _compact,
                        onPressed: doc.pages.isEmpty
                            ? null
                            : () => showExportSheet(context, library, doc),
                        child: const Text('Xuất PDF / JPG', maxLines: 1, softWrap: false),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Builder(
                      builder: (button) => FilledButton.icon(
                        style: _compact,
                        onPressed: doc.pages.isEmpty
                            ? null
                            : () => shareDocuments(button, library, [doc]),
                        icon: const Icon(Icons.ios_share),
                        label: const Text('Chia sẻ'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _tile(BuildContext context, ScanDocument doc, int i) {
    final page = doc.pages[i];
    final scheme = Theme.of(context).colorScheme;
    final image = Image.file(
      File(library.pathOf(page.thumb)),
      fit: BoxFit.contain,
      gaplessPlayback: true,
    );
    return LayoutBuilder(
      builder: (context, box) => DragTarget<String>(
        onWillAcceptWithDetails: (d) => d.data != page.id,
        onAcceptWithDetails: (d) {
          final from = doc.pages.indexWhere((x) => x.id == d.data);
          if (from >= 0) library.movePage(docId, from, i);
        },
        builder: (context, incoming, _) => LongPressDraggable<String>(
          data: page.id,
          feedback: SizedBox(
            width: box.maxWidth * .9,
            height: box.maxHeight * .9,
            child: Opacity(opacity: .85, child: image),
          ),
          childWhenDragging: const SizedBox.expand(),
          child: Material(
            color: scheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(
                color: incoming.isEmpty ? scheme.outlineVariant : scheme.primary,
                width: incoming.isEmpty ? 1 : 3,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PageScreen(library: library, docId: docId, index: i),
                ),
              ),
              child: Column(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                      child: Center(child: image),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      page.edit.kind == PageKind.idCard
                          ? '${i + 1} · Thẻ ID'
                          : '${i + 1}',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
