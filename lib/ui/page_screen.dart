import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/library.dart';
import '../imaging/processor.dart';
import '../imaging/quad.dart';
import '../models/models.dart';
import 'common.dart';
import 'crop_screen.dart';

/// Shows pages full screen with crop, rotate and filter tools.
class PageScreen extends StatefulWidget {
  const PageScreen({
    super.key,
    required this.library,
    required this.docId,
    required this.index,
  });
  final Library library;
  final String docId;
  final int index;
  @override
  State<PageScreen> createState() => _PageScreenState();
}

class _PageScreenState extends State<PageScreen> {
  late final _pages = PageController(initialPage: widget.index);
  late int _index = widget.index;
  int _busy = 0;
  List<Uint8List>? _previews;
  String? _previewKey;

  List<ScanPage> get _all => widget.library.document(widget.docId)?.pages ?? const [];
  ScanPage? get _page => _index < _all.length ? _all[_index] : null;

  @override
  void initState() {
    super.initState();
    _loadPreviews();
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _loadPreviews() async {
    final page = _page;
    if (page == null) return;
    final e = page.edit;
    // Previews depend on the crop and rotation but not on the filter.
    final key = '${page.id} ${e.quad.toJson()} ${e.turns} ${e.skew}';
    if (key == _previewKey) return;
    _previewKey = key;
    setState(() => _previews = null);
    try {
      final v = await filterPreviews(widget.library.pathOf(page.original), e);
      if (mounted && key == _previewKey) setState(() => _previews = v);
    } catch (e) {
      debugPrint('No filter previews: $e');
    }
  }

  Future<void> _edit(
    PageEdit Function(PageEdit) change, {
    List<ScanPage>? pages,
    bool straighten = false,
  }) async {
    final targets = pages ?? [?_page];
    setState(() => _busy++);
    try {
      for (final p in targets) {
        await widget.library.editPage(widget.docId, p.id, change, straighten: straighten);
      }
    } catch (e) {
      debugPrint('Edit failed: $e');
      if (mounted) showMessage(context, 'Không xử lý được trang này');
    }
    if (!mounted) return;
    setState(() => _busy--);
    unawaited(_loadPreviews());
  }

  Future<void> _crop() async {
    final page = _page;
    if (page == null) return;
    final quad = await Navigator.of(context).push<Quad>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imagePath: widget.library.pathOf(page.original),
          initial: page.edit.quad,
        ),
      ),
    );
    if (quad != null && mounted) {
      await _edit((e) => e.copyWith(quad: quad), pages: [page], straighten: true);
    }
  }

  /// Finds the sheet and its corners, then cuts and straightens the page.
  Future<void> _autoCrop() async {
    final page = _page;
    if (page == null || _busy > 0) return;
    setState(() => _busy++);
    ({PageEdit edit, bool found})? result;
    try {
      result = await widget.library.findCrop(page);
    } catch (e) {
      debugPrint('Detection failed: $e');
    }
    if (!mounted) return;
    setState(() => _busy--);
    final before = page.edit;
    final cut = result != null && result.edit.quad != before.quad;
    final turned = result != null && (result.edit.skew - before.skew).abs() >= .1;
    if (result == null || !cut && !turned) {
      return showMessage(
        context,
        result != null && result.found
            ? 'Trang đã được cắt sát và thẳng rồi'
            : 'Không tìm thấy góc trang, hãy dùng nút Cắt',
      );
    }
    final after = result.edit;
    await _edit(
      (e) => e.copyWith(quad: after.quad, skew: after.skew),
      pages: [page],
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(cut ? 'Đã tự động cắt và căn thẳng' : 'Đã căn thẳng chữ'),
          persist: false,
          action: SnackBarAction(
            label: 'Hoàn tác',
            onPressed: () {
              if (mounted) {
                _edit(
                  (e) => e.copyWith(quad: before.quad, skew: before.skew),
                  pages: [page],
                );
              }
            },
          ),
        ),
      );
  }

  Future<void> _delete() async {
    final page = _page;
    if (page == null ||
        !await confirm(
          context,
          title: 'Xóa trang ${_index + 1}?',
          message: 'Trang và ảnh gốc sẽ bị xóa hẳn.',
          action: 'Xóa',
        )) {
      return;
    }
    await widget.library.deletePage(widget.docId, page.id);
    if (!mounted) return;
    if (_all.isEmpty) return Navigator.pop(context);
    setState(() => _index = _index.clamp(0, _all.length - 1));
    unawaited(_loadPreviews());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.library,
    builder: (context, _) {
      final pages = _all;
      final scheme = Theme.of(context).colorScheme;
      final width =
          MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context);
      return Scaffold(
        appBar: AppBar(
          title: Text('Trang ${_index + 1}/${pages.length}'),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(3),
            child: _busy > 0
                ? const LinearProgressIndicator(minHeight: 3)
                : const SizedBox(height: 3),
          ),
          actions: [
            IconButton(
              tooltip: 'Xóa trang',
              onPressed: _busy > 0 ? null : _delete,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        body: PageView.builder(
          controller: _pages,
          itemCount: pages.length,
          onPageChanged: (i) {
            setState(() => _index = i);
            _loadPreviews();
          },
          itemBuilder: (_, i) => InteractiveViewer(
            maxScale: 6,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: Image.file(
                  File(widget.library.pathOf(pages[i].image)),
                  cacheWidth: (width * 2).round().clamp(1, 2400),
                  gaplessPlayback: true,
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: Material(
          color: scheme.surface,
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 118,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                    children: [for (final f in PageFilter.values) _filterTile(f, scheme)],
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _tool(Icons.auto_fix_high, 'Tự động cắt', _autoCrop),
                    _tool(Icons.crop, 'Cắt', _crop),
                    _tool(
                      Icons.rotate_left,
                      'Xoay trái',
                      () => _edit((e) => e.copyWith(turns: e.turns + 3)),
                    ),
                    _tool(
                      Icons.rotate_right,
                      'Xoay phải',
                      () => _edit((e) => e.copyWith(turns: e.turns + 1)),
                    ),
                    if (pages.length > 1)
                      _tool(Icons.layers_outlined, 'Lọc tất cả', () {
                        final f = _page?.edit.filter;
                        if (f == null) return;
                        _edit(
                          (e) => e.copyWith(filter: f),
                          pages: [
                            for (final p in pages)
                              if (p.edit.filter != f) p,
                          ],
                        );
                      }),
                  ],
                ),
                const SizedBox(height: 6),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _tool(IconData icon, String label, VoidCallback onTap) => Expanded(
    child: TextButton(
      style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
      onPressed: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon),
          const SizedBox(height: 2),
          // Up to five of these share the width of a phone.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
    ),
  );

  Widget _filterTile(PageFilter f, ColorScheme scheme) {
    final selected = _page?.edit.filter == f;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: selected ? null : () => _edit((e) => e.copyWith(filter: f)),
        child: SizedBox(
          width: 82,
          child: Column(
            children: [
              Container(
                width: 60,
                height: 72,
                clipBehavior: Clip.antiAlias,
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: selected ? scheme.primary : scheme.outlineVariant,
                    width: selected ? 3 : 1,
                  ),
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  color: scheme.surfaceContainerHighest,
                ),
                child: _previews == null
                    ? null
                    : Image.memory(
                        _previews![f.index],
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      ),
              ),
              const SizedBox(height: 4),
              Text(
                f.label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w600 : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
