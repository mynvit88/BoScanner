import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../imaging/detector.dart' show sameCrop;
import '../imaging/processor.dart';
import '../imaging/quad.dart';
import '../models/models.dart';

enum SortOrder {
  modified('Mới sửa gần đây'),
  created('Mới tạo gần đây'),
  name('Tên A–Z');

  const SortOrder(this.label);
  final String label;
}

/// A photo already stored in the library together with the crop to start from.
class PreparedPhoto {
  const PreparedPhoto(this.original, this.edit, {this.detected = true});
  final String original;
  final PageEdit edit;

  /// False when no page was found and the crop is simply the whole photo.
  final bool detected;
}

/// All folders and documents. Kept as image files plus one JSON index.
class Library extends ChangeNotifier {
  Library._(this.root);

  final Directory root;
  final List<Folder> _folders = [];
  final List<ScanDocument> _documents = [];
  SortOrder _sort = SortOrder.modified;
  bool _autoCapture = false;

  static Future<Library> open(Directory root) async {
    await root.create(recursive: true);
    final lib = Library._(root);
    await lib._load();
    return lib;
  }

  File get _index => File(p.join(root.path, 'index.json'));
  File get _backup => File(p.join(root.path, 'index.bak.json'));

  String pathOf(String name) => p.join(root.path, name);

  // --- queries -------------------------------------------------------------

  SortOrder get sort => _sort;

  /// Whether the camera shoots by itself; remembered between scans.
  bool get autoCapture => _autoCapture;
  bool get isEmpty => _folders.isEmpty && _documents.isEmpty;

  Folder? folder(String? id) => _folders.where((f) => f.id == id).firstOrNull;
  ScanDocument? document(String id) => _documents.where((d) => d.id == id).firstOrNull;

  List<Folder> foldersIn(String? parent) =>
      _folders.where((f) => f.parentId == parent).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  List<ScanDocument> documentsIn(String? folder) =>
      _sorted(_documents.where((d) => d.folderId == folder));

  List<ScanDocument> search(String query) {
    final q = query.trim().toLowerCase();
    return _sorted(_documents.where((d) => d.name.toLowerCase().contains(q)));
  }

  /// Ancestors of [id] from the top level down, including itself.
  List<Folder> trail(String? id) {
    final out = <Folder>[];
    for (var f = folder(id); f != null; f = folder(f.parentId)) {
      out.insert(0, f);
    }
    return out;
  }

  /// Documents in [id] and in every folder below it.
  int countIn(String id) =>
      documentsIn(id).length + foldersIn(id).fold(0, (n, f) => n + countIn(f.id));

  List<ScanDocument> _sorted(Iterable<ScanDocument> docs) => docs.toList()
    ..sort(
      (a, b) => switch (_sort) {
        SortOrder.modified => b.modified.compareTo(a.modified),
        SortOrder.created => b.created.compareTo(a.created),
        SortOrder.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      },
    );

  // --- folders and documents -----------------------------------------------

  Future<void> setSort(SortOrder value) {
    _sort = value;
    return _changed();
  }

  Future<void> setAutoCapture(bool value) {
    _autoCapture = value;
    return _changed();
  }

  Future<Folder> createFolder(String name, {String? parent}) async {
    final f = Folder(id: _newId(), name: name, parentId: parent);
    _folders.add(f);
    await _changed();
    return f;
  }

  Future<void> renameFolder(String id, String name) async {
    folder(id)?.name = name;
    await _changed();
  }

  /// Deletes the folder with everything inside it.
  Future<void> deleteFolder(String id) async {
    final files = <String>[];
    void drop(String id) {
      for (final f in foldersIn(id)) {
        drop(f.id);
      }
      for (final d in documentsIn(id)) {
        files.addAll(d.pages.expand(_filesOf));
        _documents.remove(d);
      }
      _folders.removeWhere((f) => f.id == id);
    }

    drop(id);
    await _changed();
    await _deleteUnused(files);
  }

  Future<ScanDocument> createDocument(String name, {String? folder}) async {
    final now = DateTime.now();
    final d = ScanDocument(
      id: _newId(),
      name: name,
      created: now,
      modified: now,
      folderId: folder,
    );
    _documents.add(d);
    await _changed();
    return d;
  }

  Future<void> renameDocument(String id, String name) async {
    final d = document(id);
    if (d == null) return;
    d
      ..name = name
      ..modified = DateTime.now();
    await _changed();
  }

  Future<void> moveDocuments(Iterable<String> ids, String? folder) async {
    for (final id in ids) {
      document(id)?.folderId = folder;
    }
    await _changed();
  }

  Future<void> deleteDocuments(Iterable<String> ids) async {
    final docs = ids.map(document).nonNulls.toList();
    _documents.removeWhere(docs.contains);
    await _changed();
    await _deleteUnused(docs.expand((d) => d.pages).expand(_filesOf));
  }

  /// Moves all pages into the first document of [ids] and removes the others.
  Future<ScanDocument?> mergeDocuments(List<String> ids) async {
    final docs = ids.map(document).nonNulls.toList();
    if (docs.isEmpty) return null;
    final target = docs.first;
    for (final d in docs.skip(1)) {
      target.pages.addAll(d.pages);
      _documents.remove(d);
    }
    target.modified = DateTime.now();
    await _changed();
    return target;
  }

  // --- pages ---------------------------------------------------------------

  /// Copies a photo into the library and looks for the page in it.
  Future<PreparedPhoto> preparePhoto(
    String source, {
    PageKind kind = PageKind.document,
  }) async {
    final name = '${_newId()}_o.jpg';
    await importPhoto(source, pathOf(name));
    final quad = await detectInFile(pathOf(name));
    return PreparedPhoto(
      name,
      PageEdit(quad: quad ?? Quad.full, kind: kind),
      detected: quad != null,
    );
  }

  /// Turns one photo of an open book into a left and a right page.
  Future<List<PreparedPhoto>> prepareBook(String source) async {
    final photo = await preparePhoto(source);
    final (a, b) = await splitBook(pathOf(photo.original), photo.edit.quad);
    return [
      for (final q in [a, b])
        PreparedPhoto(
          photo.original,
          photo.edit.copyWith(quad: q),
          detected: photo.detected,
        ),
    ];
  }

  Future<void> discardPhoto(PreparedPhoto photo) => _deleteUnused([photo.original]);

  Future<ScanPage?> addPage(String docId, PreparedPhoto photo) => _queued(() async {
    final edit = await _straightened(photo.original, photo.edit);
    final page = await _render(_newId(), photo.original, edit);
    final d = document(docId);
    if (d == null) {
      await _deleteUnused(_filesOf(page));
      return null;
    }
    d.pages.add(page);
    d.modified = DateTime.now();
    await _changed();
    return page;
  });

  /// Edits run one after another and each sees the result of the previous one,
  /// so quick repeated taps on "rotate" all count. After a new crop, [straighten]
  /// aligns the text in it.
  Future<void> editPage(
    String docId,
    String pageId,
    PageEdit Function(PageEdit) change, {
    bool straighten = false,
  }) => _queued(() async {
    ScanPage? find() => document(docId)?.pages.where((x) => x.id == pageId).firstOrNull;
    final old = find();
    if (old == null) return;
    var edit = change(old.edit);
    if (straighten) edit = await _straightened(old.original, edit);
    final page = await _render(old.id, old.original, edit);
    final d = document(docId);
    final at = d?.pages.indexWhere((x) => x.id == pageId) ?? -1;
    if (d == null || at < 0) {
      await _deleteUnused(_filesOf(page));
      return;
    }
    d.pages[at] = page;
    d.modified = DateTime.now();
    await _changed();
    await _deleteUnused([old.image, old.thumb]);
  });

  Future<PageEdit> _straightened(String original, PageEdit edit) async {
    // Cards have too little text; their edges say more.
    if (edit.kind == PageKind.idCard) return edit;
    return edit.copyWith(skew: await skewInFile(pathOf(original), edit.quad));
  }

  /// The crop and slant that suit [page] best. Keeps the present crop when no
  /// sheet can be made out.
  Future<({PageEdit edit, bool found})> findCrop(ScanPage page) async {
    // Both pages of a book are cut from one photo, in which the search would
    // find the whole spread again.
    final sharing = _documents
        .expand((d) => d.pages)
        .where((x) => x.original == page.original);
    final quad = await recropInFile(
      pathOf(page.original),
      page.edit.quad,
      wholePhoto: sharing.length < 2,
    );
    // Cutting the same page again must not make it creep.
    final keep = quad == null || quad.distanceTo(page.edit.quad) <= sameCrop;
    final edit = await _straightened(
      page.original,
      keep ? page.edit : page.edit.copyWith(quad: quad),
    );
    return (edit: edit, found: quad != null);
  }

  Future<void> movePage(String docId, int from, int to) async {
    final d = document(docId);
    if (d == null || from == to) return;
    d.pages.insert(to, d.pages.removeAt(from));
    d.modified = DateTime.now();
    await _changed();
  }

  Future<void> deletePage(String docId, String pageId) async {
    final d = document(docId);
    final page = d?.pages.where((x) => x.id == pageId).firstOrNull;
    if (d == null || page == null) return;
    d.pages.remove(page);
    d.modified = DateTime.now();
    await _changed();
    await _deleteUnused(_filesOf(page));
  }

  Future<ScanPage> _render(String id, String original, PageEdit edit) async {
    // A new name per version keeps Flutter's image cache from showing old ones.
    final base = _newId();
    final page = ScanPage(
      id: id,
      original: original,
      image: '${base}_p.jpg',
      thumb: '${base}_t.jpg',
      edit: edit,
    );
    await renderPage(
      RenderJob(
        source: pathOf(original),
        image: pathOf(page.image),
        thumb: pathOf(page.thumb),
        edit: edit,
      ),
    );
    return page;
  }

  // --- storage -------------------------------------------------------------

  static List<String> _filesOf(ScanPage x) => [x.original, x.image, x.thumb];

  /// Both halves of a book share one photo, so check before deleting.
  Future<void> _deleteUnused(Iterable<String> names) async {
    final used = {for (final d in _documents) ...d.pages.expand(_filesOf)};
    for (final n in names.toSet().difference(used)) {
      try {
        await File(pathOf(n)).delete();
      } on FileSystemException {
        // Already gone.
      }
    }
  }

  Future<void> _tail = Future.value();

  Future<T> _queued<T>(Future<T> Function() job) {
    final result = _tail.then((_) => job());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _saveTail = Future.value();

  Future<void> _changed() {
    notifyListeners();
    final json = jsonEncode({
      'version': 1,
      'sort': _sort.name,
      'autoCapture': _autoCapture,
      'folders': [for (final f in _folders) f.toJson()],
      'documents': [for (final d in _documents) d.toJson()],
    });
    final result = _saveTail.then((_) => _write(json));
    _saveTail = result.catchError((_) {});
    return result;
  }

  Future<void> _write(String json) async {
    final tmp = File('${_index.path}.tmp');
    await tmp.writeAsString(json, flush: true);
    if (await _index.exists()) await _index.copy(_backup.path);
    await tmp.rename(_index.path);
  }

  Future<void> _load() async {
    var damaged = false;
    for (final file in [_index, _backup]) {
      if (!await file.exists()) continue;
      try {
        final j = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        final folders = [
          for (final f in j['folders'] as List)
            Folder.fromJson(f as Map<String, dynamic>),
        ];
        final documents = [
          for (final d in j['documents'] as List)
            ScanDocument.fromJson(d as Map<String, dynamic>),
        ];
        _sort = SortOrder.values.byName(j['sort'] as String);
        _autoCapture = j['autoCapture'] as bool? ?? false;
        _folders.addAll(folders);
        _documents.addAll(documents);
        if (file.path == _index.path) await _sweep();
        return;
      } catch (e) {
        damaged = true;
        debugPrint('Unreadable index ${file.path}: $e');
        // Keep the damaged file for recovery instead of overwriting it.
        final stamp = DateTime.now().millisecondsSinceEpoch;
        await file.rename('${file.path}.damaged-$stamp');
      }
    }
    if (damaged) debugPrint('Library index could not be restored');
  }

  /// Removes images left behind when the app was closed in the middle of a scan.
  Future<void> _sweep() async {
    final used = {for (final d in _documents) ...d.pages.expand(_filesOf)};
    await for (final e in root.list()) {
      final name = p.basename(e.path);
      if (e is File && name.endsWith('.jpg') && !used.contains(name)) {
        e.delete().ignore();
      }
    }
  }

  static final _random = Random.secure();
  static String _newId() =>
      DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
      _random.nextInt(1 << 32).toRadixString(36).padLeft(7, '0');
}
