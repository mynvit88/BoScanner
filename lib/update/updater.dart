import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Where version.json is published: a Google Drive share link of the file, open
/// to anyone with the link. Empty means no update check. See docs/app-update.md.
const updateManifestUrl = String.fromEnvironment(
  'UPDATE_MANIFEST_URL',
  defaultValue:
      'https://drive.google.com/file/d/165egHIxKnRaHZtVYpJmoiYmQXhTKkICr/view?usp=sharing',
);

/// The newest version, as described by version.json.
class AppRelease {
  const AppRelease({
    required this.versionCode,
    required this.versionName,
    required this.minVersionCode,
    required this.apkUrl,
    required this.notes,
  });

  final int versionCode, minVersionCode;
  final String versionName, apkUrl, notes;

  factory AppRelease.fromJson(Map<String, dynamic> j) => AppRelease(
    versionCode: (j['version_code'] as num).toInt(),
    versionName: j['version_name'] as String? ?? '',
    minVersionCode: (j['min_version_code'] as num?)?.toInt() ?? 0,
    apkUrl: j['apk_url'] as String,
    notes: j['notes'] as String? ?? '',
  );
}

enum CheckResult { newVersion, upToDate, failed }

enum UpdateStatus { idle, downloading, needPermission, readyToInstall, failed }

class Download {
  const Download(this.status, this.length, this.body);
  final int status;

  /// Size in bytes, or -1 when the server does not tell.
  final int length;
  final Stream<List<int>> body;
}

/// The parts of the system the updater needs; replaced in tests.
class UpdateSystem {
  const UpdateSystem();
  static const _channel = MethodChannel('boscanner/app_update');

  Future<int> installedVersion() async =>
      int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;

  Future<Directory> folder() async =>
      Directory(p.join((await getTemporaryDirectory()).path, 'app_update'));

  Future<bool> canInstall() async =>
      await _channel.invokeMethod<bool>('canInstallPackages') ?? false;

  Future<void> openInstallSettings() =>
      _channel.invokeMethod('openInstallPermissionSettings');

  Future<void> install(String path) => _channel.invokeMethod('installApk', path);

  Future<Download> get(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(uri);
      final r = await request.close().timeout(const Duration(seconds: 30));
      return Download(r.statusCode, r.contentLength, r);
    } finally {
      // Lets the running response finish.
      client.close();
    }
  }
}

/// Updates the APK, which is handed out outside Google Play.
class Updater extends ChangeNotifier {
  Updater({this.manifestUrl = updateManifestUrl, this.system = const UpdateSystem()});

  final String manifestUrl;
  final UpdateSystem system;
  static const _checkInterval = Duration(minutes: 10);

  /// A newer version the user should hear about, or null.
  AppRelease? get release => _release;
  AppRelease? _release;

  /// The installed version is no longer supported.
  bool get forced => _forced;
  bool _forced = false;

  UpdateStatus get status => _status;
  UpdateStatus _status = UpdateStatus.idle;

  /// Share of the file already loaded, or null when its size is unknown.
  double? get progress => _progress;
  double? _progress;

  String get error => _error;
  String _error = '';

  Future<CheckResult>? _checking;
  final _sinceCheck = Stopwatch();
  int? _postponed;
  String? _apk;

  /// Counts up to make a running download stop.
  int _job = 0;

  bool get enabled => manifestUrl.isNotEmpty;

  /// Looks for a new version, at most every ten minutes, and leaves out one that
  /// was put off.
  Future<void> check() async {
    if (!enabled || _checking != null || _release != null) return;
    if (_sinceCheck.isRunning && _sinceCheck.elapsed < _checkInterval) return;
    await _look();
  }

  /// Looks right away because the user asked to, also for a version put off.
  Future<CheckResult> checkNow() async {
    await _checking;
    if (_release != null) return CheckResult.newVersion;
    _postponed = null;
    return _look();
  }

  Future<CheckResult> _look() =>
      _checking ??= _fetch().whenComplete(() => _checking = null);

  Future<CheckResult> _fetch() async {
    _sinceCheck
      ..reset()
      ..start();
    try {
      final r = await system.get(downloadUri(manifestUrl));
      if (r.status != 200) throw HttpException('HTTP ${r.status}');
      final text = await utf8.decodeStream(r.body).timeout(const Duration(seconds: 15));
      final latest = AppRelease.fromJson(jsonDecode(text) as Map<String, dynamic>);
      final installed = await system.installedVersion();
      if (installed >= latest.versionCode) {
        await _clear();
        return CheckResult.upToDate;
      }
      final forced = installed < latest.minVersionCode;
      if (!forced && _postponed == latest.versionCode) {
        return CheckResult.newVersion;
      }
      _forced = forced;
      _release = latest;
      _set(UpdateStatus.idle);
      return CheckResult.newVersion;
    } catch (e) {
      // Being offline must never keep anyone from scanning.
      debugPrint('Update check failed: $e');
      return CheckResult.failed;
    }
  }

  /// "Later": stops a running download and stays quiet until the next start.
  void postpone() {
    if (_forced || _release == null) return;
    _job++;
    _postponed = _release!.versionCode;
    _release = null;
    _set(UpdateStatus.idle);
  }

  /// Loads the APK unless that is done already, then opens the installer.
  Future<void> update() async {
    final r = _release;
    if (r == null || _status == UpdateStatus.downloading) return;
    final job = ++_job;
    try {
      if (_apk == null || !await File(_apk!).exists()) {
        _progress = null;
        _set(UpdateStatus.downloading);
        final apk = await _load(r, job);
        if (apk == null) return;
        _apk = apk;
      }
      await _install(askPermission: true);
    } catch (e) {
      debugPrint('Update failed: $e');
      if (job != _job) return;
      _error = e is FormatException ? e.message : 'Vui lòng kiểm tra mạng rồi thử lại.';
      _set(UpdateStatus.failed);
    }
  }

  /// Call when the app comes back to the front: the user may return from the
  /// settings, where installing had to be allowed first.
  Future<void> resumed() async {
    if (_status == UpdateStatus.needPermission) {
      try {
        await _install(askPermission: false);
      } catch (e) {
        debugPrint('Install failed: $e');
      }
    } else {
      await check();
    }
  }

  Future<String?> _load(AppRelease r, int job) async {
    await _clear();
    final dir = await system.folder();
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'update_${r.versionCode}.apk'));
    final d = await system.get(downloadUri(r.apkUrl));
    if (d.status != 200) throw HttpException('HTTP ${d.status}');
    var received = 0;
    final out = file.openWrite();
    try {
      await for (final chunk in d.body.timeout(const Duration(seconds: 60))) {
        if (job != _job) return null;
        out.add(chunk);
        received += chunk.length;
        if (d.length > 0) {
          final before = ((_progress ?? 0) * 100).floor();
          _progress = received / d.length;
          if ((_progress! * 100).floor() != before) notifyListeners();
        }
      }
    } finally {
      await out.close();
    }
    if (job != _job) return null;
    if (d.length > 0 && received != d.length) throw const HttpException('Incomplete');
    // Drive answers with a web page when the file is not shared publicly. An APK
    // is a zip file and starts with "PK".
    final head = received < 2 ? const <int>[] : await file.openRead(0, 2).first;
    if (head.length < 2 || head[0] != 0x50 || head[1] != 0x4B) {
      await file.delete();
      throw const FormatException(
        'File tải về không phải APK (kiểm tra quyền chia sẻ trên Google Drive).',
      );
    }
    return file.path;
  }

  Future<void> _install({required bool askPermission}) async {
    if (!await system.canInstall()) {
      _set(UpdateStatus.needPermission);
      if (askPermission) await system.openInstallSettings();
      return;
    }
    _set(UpdateStatus.readyToInstall);
    await system.install(_apk!);
  }

  Future<void> _clear() async {
    _apk = null;
    final dir = await system.folder();
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  void _set(UpdateStatus s) {
    _status = s;
    notifyListeners();
  }
}

/// Turns a Google Drive share link ("https://drive.google.com/file/d/ID/view" or
/// "...open?id=ID") into one that serves the file itself. Other links stay.
/// Only secure links are accepted, apart from a test server on the same machine.
Uri downloadUri(String link) {
  final uri = Uri.parse(link.trim());
  final local = uri.host == 'localhost' || uri.host == '127.0.0.1';
  if (uri.scheme != 'https' && !local) {
    throw FormatException('Link không an toàn: $link');
  }
  if (uri.host != 'drive.google.com') return uri;
  final at = uri.pathSegments.indexOf('d') + 1;
  final id = at > 0 && at < uri.pathSegments.length
      ? uri.pathSegments[at]
      : uri.queryParameters['id'] ?? '';
  if (id.isEmpty) return uri;
  return Uri.https('drive.usercontent.google.com', '/download', {
    'id': id,
    'export': 'download',
    'confirm': 't',
  });
}
