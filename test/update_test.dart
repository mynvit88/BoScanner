import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bo_scanner/ui/about_screen.dart';
import 'package:bo_scanner/ui/update_dialog.dart';
import 'package:bo_scanner/update/updater.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSystem extends UpdateSystem {
  FakeSystem(this.dir);
  final Directory dir;
  int installed = 1, minimum = 1, latest = 2;
  bool allowed = true, offline = false;
  int settingsOpened = 0, requests = 0;
  final installs = <String>[];
  Stream<List<int>> Function() apk = () => Stream.value(utf8.encode('PK-new'));
  int apkLength = 6;

  @override
  Future<int> installedVersion() async => installed;
  @override
  Future<Directory> folder() async => dir;
  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> openInstallSettings() async => settingsOpened++;
  @override
  Future<void> install(String path) async => installs.add(path);
  @override
  Future<Download> get(Uri uri) async {
    if (offline) throw const SocketException('offline');
    requests++;
    if (uri.path.endsWith('.apk')) return Download(200, apkLength, apk());
    final json = jsonEncode({
      'version_code': latest,
      'version_name': '1.1.0',
      'min_version_code': minimum,
      'apk_url': 'https://example.com/a.apk',
      'notes': 'Quét nhanh hơn',
    });
    return Download(200, -1, Stream.value(utf8.encode(json)));
  }
}

void main() {
  late Directory tmp;
  late FakeSystem system;
  late Updater updater;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('boscanner');
    system = FakeSystem(Directory('${tmp.path}/app_update'));
    updater = Updater(manifestUrl: 'https://example.com/version.json', system: system);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('Drive links lead to the file; insecure links are refused', () {
    const direct =
        'https://drive.usercontent.google.com/download?id=AB_1&export=download&confirm=t';
    for (final link in [
      'https://drive.google.com/file/d/AB_1/view?usp=sharing',
      ' https://drive.google.com/open?id=AB_1 ',
    ]) {
      expect(downloadUri(link).toString(), direct);
    }
    expect(downloadUri('https://a.vn/v.json').toString(), 'https://a.vn/v.json');
    expect(() => downloadUri('http://a.vn/v.json'), throwsFormatException);
  });

  test('offers newer versions only, and insists on unsupported ones', () async {
    await updater.check();
    expect((updater.release!.versionCode, updater.forced), (2, false));

    system.minimum = 2;
    updater = Updater(manifestUrl: updater.manifestUrl, system: system);
    await updater.check();
    expect(updater.forced, isTrue);
    updater.postpone();
    expect(updater.release, isNotNull);

    system.installed = 2;
    updater = Updater(manifestUrl: updater.manifestUrl, system: system);
    await updater.check();
    expect(updater.release, isNull);
  });

  test('stays quiet without a link, offline and within ten minutes', () async {
    await Updater(manifestUrl: '', system: system).check();
    expect(system.requests, 0);
    system.offline = true;
    await updater.check();
    expect(updater.release, isNull);
    system.offline = false;
    await updater.check();
    expect(system.requests, 0);
  });

  test('loads and installs; a second try does not load again', () async {
    await updater.check();
    await updater.update();
    expect(updater.status, UpdateStatus.readyToInstall);
    expect(File(system.installs.single).readAsStringSync(), 'PK-new');
    await updater.update();
    expect(system.installs.length, 2);
    expect(system.requests, 2);
  });

  test('asks for the permission once and goes on when it is given', () async {
    system.allowed = false;
    await updater.check();
    await updater.update();
    expect(updater.status, UpdateStatus.needPermission);
    // Coming back without having allowed it must not open the settings again.
    await updater.resumed();
    expect((system.settingsOpened, system.installs.length), (1, 0));
    system.allowed = true;
    await updater.resumed();
    expect(system.installs.length, 1);
  });

  test('refuses web pages and incomplete files', () async {
    await updater.check();
    system.apk = () => Stream.value(utf8.encode('<html>'));
    await updater.update();
    expect(updater.status, UpdateStatus.failed);
    expect(updater.error, contains('không phải APK'));
    system.apk = () => Stream.value(utf8.encode('PK'));
    await updater.update();
    expect(updater.status, UpdateStatus.failed);
    expect(system.installs, isEmpty);
  });

  test('"later" stops the download', () async {
    final body = StreamController<List<int>>();
    system.apk = () => body.stream;
    await updater.check();
    final running = updater.update();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(updater.status, UpdateStatus.downloading);
    updater.postpone();
    body.add(utf8.encode('PK-new'));
    await running;
    expect(system.installs, isEmpty);
    expect(updater.status, UpdateStatus.idle);
  });

  testWidgets('the about screen finds a version that was put off', (t) async {
    await t.runAsync(updater.check);
    updater.postpone();
    await t.pumpWidget(MaterialApp(home: AboutScreen(updater: updater)));
    Future<void> tap() async {
      await t.tap(find.text('Kiểm tra cập nhật'));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pumpAndSettle();
    }

    await tap();
    expect(find.text('Có phiên bản mới'), findsOneWidget);
    await t.tap(find.text('Để sau'));
    await t.pumpAndSettle();

    system.offline = true;
    await tap();
    expect(find.textContaining('Không kiểm tra được'), findsOneWidget);

    system
      ..offline = false
      ..installed = 2;
    await tap();
    expect(find.text('Bạn đang dùng phiên bản mới nhất'), findsOneWidget);

    await t.pumpWidget(const MaterialApp(home: AboutScreen()));
    expect(find.text('Kiểm tra cập nhật'), findsNothing);
  });

  group('dialog', () {
    final navigator = GlobalKey<NavigatorState>();
    Future<void> start(WidgetTester t) => t.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: UpdateGate(
          updater: updater,
          child: const Scaffold(body: Text('home')),
        ),
      ),
    );

    testWidgets('can be put off', (t) async {
      await start(t);
      await t.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('Có phiên bản mới'), findsOneWidget);
      expect(find.text('Phiên bản mới: 1.1.0'), findsOneWidget);
      expect(find.text('Quét nhanh hơn'), findsOneWidget);
      await t.tap(find.text('Để sau'));
      await t.pumpAndSettle(const Duration(seconds: 1));
      expect(find.byType(AlertDialog), findsNothing);
      expect(updater.release, isNull);
    });

    testWidgets('a required update cannot be closed', (t) async {
      system.minimum = 2;
      await start(t);
      await t.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('Cần cập nhật ứng dụng'), findsOneWidget);
      expect(find.text('Để sau'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Cần cập nhật ứng dụng'), findsOneWidget);
    });

    testWidgets('waits until the home screen is back', (t) async {
      await start(t);
      unawaited(
        navigator.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('scan'))),
        ),
      );
      await t.pumpAndSettle(const Duration(seconds: 1));
      expect(updater.release, isNotNull);
      expect(find.byType(AlertDialog), findsNothing);
      navigator.currentState!.pop();
      await t.pumpAndSettle(const Duration(seconds: 1));
      expect(find.byType(AlertDialog), findsOneWidget);
    });
  });
}
