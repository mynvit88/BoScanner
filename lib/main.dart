import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'data/library.dart';
import 'ui/home_screen.dart';
import 'ui/update_dialog.dart';
import 'update/updater.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final docs = await getApplicationDocumentsDirectory();
  final library = await Library.open(Directory(p.join(docs.path, 'library')));
  // iOS apps can only be updated by the App Store.
  runApp(BoScannerApp(library: library, updater: Platform.isAndroid ? Updater() : null));
}

class BoScannerApp extends StatelessWidget {
  const BoScannerApp({super.key, required this.library, this.updater});
  final Library library;

  /// Looks for new versions; none are announced without it.
  final Updater? updater;

  static ThemeData _theme(Brightness b) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF1D5C63),
      brightness: b,
    );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surfaceContainerLow,
      appBarTheme: AppBarTheme(backgroundColor: scheme.surfaceContainerLow),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'BoScanner',
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: switch (updater) {
      final u? => UpdateGate(
        updater: u,
        child: HomeScreen(library: library, updater: u),
      ),
      null => HomeScreen(library: library),
    },
  );
}
