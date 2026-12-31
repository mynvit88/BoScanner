import 'dart:io';

import 'package:flutter/material.dart';

import '../data/library.dart';
import '../export/exporter.dart';
import '../models/models.dart';
import 'common.dart';

/// Usual paperwork in accounting, offered as names with the scan date.
const nameSuggestions = ['Hóa đơn', 'Phiếu thu', 'Phiếu chi', 'Hợp đồng', 'Chứng từ'];

/// Asks for proper names for those of [docs] that still have an automatic one
/// and stores them. Returns false when the user backs out.
Future<bool> nameBeforeSharing(
  BuildContext context,
  Library library,
  List<ScanDocument> docs,
) async {
  final unnamed = docs.where((d) => isDefaultName(d.name)).toList();
  if (unnamed.isEmpty) return true;
  final names = await showModalBottomSheet<List<String>>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _NameSheet(library: library, docs: unnamed),
  );
  if (names == null) return false;
  for (final (i, name) in names.indexed) {
    if (name.isNotEmpty) await library.renameDocument(unnamed[i].id, name);
  }
  return true;
}

class _NameSheet extends StatefulWidget {
  const _NameSheet({required this.library, required this.docs});
  final Library library;
  final List<ScanDocument> docs;
  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  late final _texts = [for (final _ in widget.docs) TextEditingController()];

  @override
  void dispose() {
    for (final t in _texts) {
      t.dispose();
    }
    super.dispose();
  }

  void _suggest(int i, String kind) {
    final name = uniqueName('$kind ${formatDay(widget.docs[i].created)}', {
      for (final d in widget.library.search('')) d.name,
      for (final (j, t) in _texts.indexed)
        if (j != i) t.text.trim(),
    });
    // The cursor stays at the end, for adding a customer or a number.
    _texts[i].value = TextEditingValue(
      text: name,
      selection: TextSelection.collapsed(offset: name.length),
    );
  }

  void _submit() => Navigator.pop(context, [for (final t in _texts) t.text.trim()]);

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              'Đặt tên trước khi gửi',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [for (var i = 0; i < widget.docs.length; i++) _entry(i)],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            child: FilledButton.icon(
              onPressed: _submit,
              icon: const Icon(Icons.ios_share),
              label: const Text('Tiếp tục chia sẻ'),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _entry(int i) {
    final doc = widget.docs[i];
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                if (doc.pages.isNotEmpty) ...[
                  Image.file(
                    File(widget.library.pathOf(doc.pages.first.thumb)),
                    width: 44,
                    height: 58,
                    cacheWidth: 132,
                    fit: BoxFit.cover,
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: TextField(
                    controller: _texts[i],
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      // Left empty, the document keeps this name.
                      hintText: doc.name,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Row(
              spacing: 8,
              children: [
                for (final s in nameSuggestions)
                  ActionChip(label: Text(s), onPressed: () => _suggest(i, s)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
