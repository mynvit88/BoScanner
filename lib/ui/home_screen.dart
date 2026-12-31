import 'dart:io';

import 'package:flutter/material.dart';

import '../data/library.dart';
import '../models/models.dart';
import '../update/updater.dart';
import 'about_screen.dart';
import 'common.dart';
import 'document_screen.dart';
import 'export_sheet.dart';
import 'scan_flow.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.library, this.updater});
  final Library library;
  final Updater? updater;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String? _folder;
  String? _query; // null while not searching
  final _selected = <String>[]; // in tapping order, which is the merge order

  Library get _lib => widget.library;

  void _goTo(String? folder) => setState(() {
    _folder = folder;
    _selected.clear();
  });

  void _toggle(String id) => setState(() {
    if (!_selected.remove(id)) _selected.add(id);
  });

  Future<void> _newFolder() async {
    final name = await askName(context, title: 'Thư mục mới', action: 'Tạo');
    if (name != null) await _lib.createFolder(name, parent: _folder);
  }

  Future<void> _renameFolder(Folder f) async {
    final name = await askName(
      context,
      title: 'Đổi tên thư mục',
      action: 'Lưu',
      initial: f.name,
    );
    if (name != null) await _lib.renameFolder(f.id, name);
  }

  Future<void> _deleteFolder(Folder f) async {
    final n = _lib.countIn(f.id);
    final ok = await confirm(
      context,
      title: 'Xóa thư mục "${f.name}"?',
      message: n == 0
          ? 'Thư mục này không có tài liệu nào.'
          : '$n tài liệu bên trong cũng sẽ bị xóa hẳn.',
      action: 'Xóa',
    );
    if (ok) await _lib.deleteFolder(f.id);
  }

  Future<void> _moveSelected() async {
    final to = await pickFolder(context, _lib);
    if (to == null) return;
    await _lib.moveDocuments(_selected, to.id);
    if (mounted) setState(_selected.clear);
  }

  Future<void> _mergeSelected() async {
    final first = _lib.document(_selected.first);
    if (first == null) return;
    final ok = await confirm(
      context,
      title: 'Gộp ${_selected.length} tài liệu?',
      message: 'Các trang được nối theo thứ tự đã chọn vào "${first.name}".',
      action: 'Gộp',
    );
    if (!ok) return;
    await _lib.mergeDocuments(List.of(_selected));
    if (mounted) setState(_selected.clear);
  }

  Future<void> _deleteSelected() async {
    final ok = await confirm(
      context,
      title: 'Xóa ${_selected.length} tài liệu?',
      message: 'Tài liệu đã xóa không khôi phục được.',
      action: 'Xóa',
    );
    if (!ok) return;
    await _lib.deleteDocuments(List.of(_selected));
    if (mounted) setState(_selected.clear);
  }

  Future<void> _shareSelected(BuildContext button) async {
    final docs = _selected.map(_lib.document).nonNulls.toList();
    final sent = await shareDocuments(button, _lib, docs);
    // Still selected after backing out, to try again.
    if (sent && mounted) setState(_selected.clear);
  }

  void _back() => setState(() {
    if (_selected.isNotEmpty) {
      _selected.clear();
    } else if (_query != null) {
      _query = null;
    } else {
      _folder = _lib.folder(_folder)?.parentId;
    }
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _lib,
    builder: (context, _) {
      final searching = _query != null;
      final folders = searching ? const <Folder>[] : _lib.foldersIn(_folder);
      final docs = searching ? _lib.search(_query!) : _lib.documentsIn(_folder);
      return PopScope(
        canPop: _selected.isEmpty && !searching && _folder == null,
        onPopInvokedWithResult: (done, _) {
          if (!done) _back();
        },
        child: Scaffold(
          appBar: _selected.isNotEmpty ? _selectionBar() : _mainBar(searching),
          body: folders.isEmpty && docs.isEmpty
              ? _empty(searching)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 140),
                  children: [
                    if (_folder != null && !searching) _breadcrumbs(),
                    for (final f in folders) _folderTile(f),
                    for (final d in docs) _docTile(d),
                  ],
                ),
          floatingActionButton: _selected.isNotEmpty
              ? Builder(
                  builder: (button) => FloatingActionButton.extended(
                    heroTag: 'share',
                    onPressed: () => _shareSelected(button),
                    icon: const Icon(Icons.ios_share),
                    label: Text('Chia sẻ (${_selected.length})'),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    FloatingActionButton.small(
                      heroTag: 'import',
                      tooltip: 'Nhập từ thư viện ảnh',
                      onPressed: () => importFromGallery(context, _lib, folder: _folder),
                      child: const Icon(Icons.photo_library_outlined),
                    ),
                    const SizedBox(height: 12),
                    FloatingActionButton.extended(
                      heroTag: 'scan',
                      onPressed: () => scanWithCamera(context, _lib, folder: _folder),
                      icon: const Icon(Icons.document_scanner_outlined),
                      label: const Text('Quét'),
                    ),
                  ],
                ),
        ),
      );
    },
  );

  AppBar _mainBar(bool searching) => AppBar(
    leading: searching || _folder != null ? BackButton(onPressed: _back) : null,
    title: searching
        ? TextField(
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Tìm tài liệu',
              border: InputBorder.none,
            ),
            onChanged: (v) => setState(() => _query = v),
          )
        : Text(_lib.folder(_folder)?.name ?? 'Tài liệu của tôi'),
    actions: searching
        ? null
        : [
            IconButton(
              tooltip: 'Tìm kiếm',
              icon: const Icon(Icons.search),
              onPressed: () => setState(() => _query = ''),
            ),
            IconButton(
              tooltip: 'Thư mục mới',
              icon: const Icon(Icons.create_new_folder_outlined),
              onPressed: _newFolder,
            ),
            PopupMenuButton<SortOrder>(
              tooltip: 'Sắp xếp',
              icon: const Icon(Icons.sort),
              initialValue: _lib.sort,
              onSelected: _lib.setSort,
              itemBuilder: (_) => [
                for (final s in SortOrder.values)
                  PopupMenuItem(value: s, child: Text(s.label)),
              ],
            ),
            IconButton(
              tooltip: 'Giới thiệu và phản hồi',
              icon: const Icon(Icons.info_outline),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AboutScreen(updater: widget.updater),
                ),
              ),
            ),
          ],
  );

  AppBar _selectionBar() => AppBar(
    leading: CloseButton(onPressed: _back),
    title: Text('Đã chọn ${_selected.length}'),
    actions: [
      IconButton(
        tooltip: 'Gộp thành một tài liệu',
        icon: const Icon(Icons.merge),
        onPressed: _selected.length < 2 ? null : _mergeSelected,
      ),
      IconButton(
        tooltip: 'Chuyển thư mục',
        icon: const Icon(Icons.drive_file_move_outlined),
        onPressed: _moveSelected,
      ),
      IconButton(
        tooltip: 'Xóa',
        icon: const Icon(Icons.delete_outline),
        onPressed: _deleteSelected,
      ),
    ],
  );

  Widget _empty(bool searching) => Center(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 80),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            searching ? Icons.search_off : Icons.description_outlined,
            size: 56,
            color: Theme.of(context).colorScheme.outline,
          ),
          const SizedBox(height: 12),
          Text(
            searching
                ? 'Không tìm thấy tài liệu nào'
                : 'Chưa có tài liệu nào.\nBấm Quét để chụp trang đầu tiên.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );

  Widget _breadcrumbs() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        TextButton(onPressed: () => _goTo(null), child: const Text('Tài liệu của tôi')),
        for (final f in _lib.trail(_folder)) ...[
          const Icon(Icons.chevron_right, size: 18),
          TextButton(
            onPressed: f.id == _folder ? null : () => _goTo(f.id),
            child: Text(f.name),
          ),
        ],
      ],
    ),
  );

  Widget _folderTile(Folder f) => Card.outlined(
    margin: const EdgeInsets.only(bottom: 8),
    child: ListTile(
      leading: Icon(Icons.folder, color: Theme.of(context).colorScheme.primary, size: 32),
      title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${_lib.countIn(f.id)} tài liệu'),
      onTap: () => _goTo(f.id),
      trailing: PopupMenuButton<VoidCallback>(
        onSelected: (g) => g(),
        itemBuilder: (_) => [
          PopupMenuItem(value: () => _renameFolder(f), child: const Text('Đổi tên')),
          PopupMenuItem(value: () => _deleteFolder(f), child: const Text('Xóa')),
        ],
      ),
    ),
  );

  Widget _docTile(ScanDocument d) {
    final scheme = Theme.of(context).colorScheme;
    final order = _selected.indexOf(d.id);
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 8),
      color: order >= 0 ? scheme.secondaryContainer : null,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onLongPress: () => _toggle(d.id),
        onTap: _selected.isNotEmpty
            ? () => _toggle(d.id)
            : () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DocumentScreen(library: _lib, docId: d.id),
                ),
              ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Container(
                width: 58,
                height: 76,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: d.pages.isEmpty
                    ? const Icon(Icons.description_outlined)
                    : Image.file(
                        File(_lib.pathOf(d.pages.first.thumb)),
                        fit: BoxFit.cover,
                        cacheWidth: 180,
                        gaplessPlayback: true,
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${formatDate(d.modified)}  ·  ${d.pages.length} trang',
                      style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                    ),
                  ],
                ),
              ),
              if (order >= 0)
                CircleAvatar(radius: 13, child: Text('${order + 1}'))
              else if (_selected.isEmpty)
                Builder(
                  builder: (button) => IconButton(
                    tooltip: 'Chia sẻ',
                    icon: const Icon(Icons.ios_share),
                    onPressed: () => shareDocuments(button, _lib, [d]),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
