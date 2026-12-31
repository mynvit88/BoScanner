import '../imaging/quad.dart';

enum PageFilter {
  original('Gốc'),
  magic('Magic Color'),
  lighten('Làm sáng'),
  gray('Xám'),
  bw('Đen trắng');

  const PageFilter(this.label);
  final String label;
}

/// How a page is laid out on export: ID cards share one A4 sheet.
enum PageKind { document, idCard }

/// Everything needed to rebuild a page from its untouched photo.
class PageEdit {
  const PageEdit({
    required this.quad,
    this.turns = 0,
    this.skew = 0,
    this.filter = PageFilter.original,
    this.kind = PageKind.document,
  });

  final Quad quad;
  final int turns;

  /// Slant of the text within [quad] in degrees, removed before turning.
  final double skew;
  final PageFilter filter;
  final PageKind kind;

  PageEdit copyWith({Quad? quad, int? turns, double? skew, PageFilter? filter}) =>
      PageEdit(
        quad: quad ?? this.quad,
        turns: (turns ?? this.turns) % 4,
        skew: skew ?? this.skew,
        filter: filter ?? this.filter,
        kind: kind,
      );

  Map<String, dynamic> toJson() => {
    'quad': quad.toJson(),
    'turns': turns,
    'skew': skew,
    'filter': filter.name,
    'kind': kind.name,
  };

  factory PageEdit.fromJson(Map<String, dynamic> j) => PageEdit(
    quad: Quad.fromJson(j['quad'] as List),
    turns: j['turns'] as int,
    skew: (j['skew'] as num?)?.toDouble() ?? 0,
    filter: PageFilter.values.byName(j['filter'] as String),
    kind: PageKind.values.byName(j['kind'] as String),
  );
}

/// File names are relative to the library folder, because iOS moves the app
/// container between updates.
class ScanPage {
  const ScanPage({
    required this.id,
    required this.original,
    required this.image,
    required this.thumb,
    required this.edit,
  });

  final String id, original, image, thumb;
  final PageEdit edit;

  Map<String, dynamic> toJson() => {
    'id': id,
    'original': original,
    'image': image,
    'thumb': thumb,
    'edit': edit.toJson(),
  };

  factory ScanPage.fromJson(Map<String, dynamic> j) => ScanPage(
    id: j['id'] as String,
    original: j['original'] as String,
    image: j['image'] as String,
    thumb: j['thumb'] as String,
    edit: PageEdit.fromJson(j['edit'] as Map<String, dynamic>),
  );
}

class ScanDocument {
  ScanDocument({
    required this.id,
    required this.name,
    required this.created,
    required this.modified,
    this.folderId,
    List<ScanPage>? pages,
  }) : pages = pages ?? [];

  final String id;
  String name;
  String? folderId;
  final DateTime created;
  DateTime modified;
  final List<ScanPage> pages;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'folder': folderId,
    'created': created.toIso8601String(),
    'modified': modified.toIso8601String(),
    'pages': [for (final p in pages) p.toJson()],
  };

  factory ScanDocument.fromJson(Map<String, dynamic> j) => ScanDocument(
    id: j['id'] as String,
    name: j['name'] as String,
    folderId: j['folder'] as String?,
    created: DateTime.parse(j['created'] as String),
    modified: DateTime.parse(j['modified'] as String),
    pages: [
      for (final p in j['pages'] as List) ScanPage.fromJson(p as Map<String, dynamic>),
    ],
  );
}

class Folder {
  Folder({required this.id, required this.name, this.parentId});

  final String id;
  String name;
  String? parentId;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'parent': parentId};

  factory Folder.fromJson(Map<String, dynamic> j) => Folder(
    id: j['id'] as String,
    name: j['name'] as String,
    parentId: j['parent'] as String?,
  );
}
