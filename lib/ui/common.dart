import 'package:flutter/material.dart';

import '../data/library.dart';

String two(int n) => '$n'.padLeft(2, '0');

String formatDate(DateTime d) =>
    '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';

String defaultDocumentName([DateTime? now]) {
  final d = now ?? DateTime.now();
  return 'Scan ${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}.${two(d.minute)}';
}

/// Whether a document still has the name from [defaultDocumentName].
bool isDefaultName(String name) =>
    RegExp(r'^Scan \d{4}-\d\d-\d\d \d\d\.\d\d$').hasMatch(name);

/// A date that may be part of a file name.
String formatDay(DateTime d) => '${two(d.day)}-${two(d.month)}-${d.year}';

void showMessage(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Hủy')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
              foregroundColor: Theme.of(c).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Asks for a name; returns null when cancelled or left empty.
Future<String?> askName(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
}) => showDialog<String>(
  context: context,
  builder: (_) => _NameDialog(title: title, action: action, initial: initial),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.action, required this.initial});
  final String title, action, initial;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final v = _text.text.trim();
    if (v.isNotEmpty) Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _text,
      autofocus: true,
      maxLength: 80,
      textCapitalization: TextCapitalization.sentences,
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Hủy')),
      ListenableBuilder(
        listenable: _text,
        builder: (_, _) => FilledButton(
          onPressed: _text.text.trim().isEmpty ? null : _submit,
          child: Text(widget.action),
        ),
      ),
    ],
  );
}

/// Runs [job] behind a blocking progress dialog. [job] may report progress.
Future<T> withProgress<T>(
  BuildContext context,
  String label,
  Future<T> Function(void Function(String) report) job,
) async {
  final text = ValueNotifier(label);
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: text,
                builder: (_, v, _) => Text(v),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  navigator.push(route);
  try {
    return await job((v) => text.value = v);
  } finally {
    if (route.isActive) navigator.removeRoute(route);
  }
}

class FolderChoice {
  const FolderChoice(this.id);
  final String? id;
}

/// Lets the user pick a destination folder, creating one if needed.
Future<FolderChoice?> pickFolder(BuildContext context, Library library) =>
    showModalBottomSheet<FolderChoice>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .7),
          child: ListenableBuilder(
            listenable: library,
            builder: (_, _) {
              final rows = <Widget>[];
              void walk(String? parent, int depth) {
                for (final f in library.foldersIn(parent)) {
                  rows.add(
                    ListTile(
                      contentPadding: EdgeInsets.only(left: 16.0 + depth * 20, right: 16),
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(f.name),
                      onTap: () => Navigator.pop(c, FolderChoice(f.id)),
                    ),
                  );
                  walk(f.id, depth + 1);
                }
              }

              walk(null, 1);
              return ListView(
                shrinkWrap: true,
                children: [
                  ListTile(
                    title: Text('Chuyển đến', style: Theme.of(c).textTheme.titleLarge),
                  ),
                  ListTile(
                    leading: const Icon(Icons.home_outlined),
                    title: const Text('Tài liệu của tôi'),
                    onTap: () => Navigator.pop(c, const FolderChoice(null)),
                  ),
                  ...rows,
                  ListTile(
                    leading: const Icon(Icons.create_new_folder_outlined),
                    title: const Text('Thư mục mới'),
                    onTap: () async {
                      final name = await askName(c, title: 'Thư mục mới', action: 'Tạo');
                      if (name != null) await library.createFolder(name);
                    },
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
