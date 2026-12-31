import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../update/updater.dart';
import 'common.dart';
import 'update_dialog.dart';

const developerPhone = '0981079879';
const developerEmail = 'mynvit88@gmail.com';

/// A mail to the developer, ready to open in the user's own mail app.
Uri feedbackMail(String message, {String version = '', String system = ''}) {
  final body = [
    message.trim(),
    '',
    '---',
    if (version.isNotEmpty) 'BoScanner $version',
    if (system.isNotEmpty) system,
  ].join('\n').replaceAll('\n', '\r\n');
  // Uri.queryParameters would turn spaces into "+", which mail apps show as is.
  return Uri.parse(
    'mailto:$developerEmail'
    '?subject=${Uri.encodeComponent('Phản hồi BoScanner')}'
    '&body=${Uri.encodeComponent(body)}',
  );
}

Future<bool> _open(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } on PlatformException {
    return false;
  }
}

/// App version, contact details and the way to send feedback.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key, this.updater});
  final Updater? updater;
  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  String _version = '';
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((i) {
      if (mounted) setState(() => _version = i.version);
    }, onError: (Object e) => debugPrint('No version: $e'));
  }

  Future<void> _checkUpdate(Updater updater) async {
    setState(() => _checking = true);
    final result = await updater.checkNow();
    if (!mounted) return;
    setState(() => _checking = false);
    switch (result) {
      case CheckResult.newVersion:
        await showUpdateDialog(context, updater);
      case CheckResult.upToDate:
        showMessage(context, 'Bạn đang dùng phiên bản mới nhất');
      case CheckResult.failed:
        showMessage(context, 'Không kiểm tra được, hãy thử lại khi có mạng');
    }
  }

  Future<void> _contact(Uri uri, String value) async {
    if (await _open(uri) || !mounted) return;
    await _copy(value);
  }

  Future<void> _copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) showMessage(context, 'Đã sao chép $value');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(title: const Text('Giới thiệu')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Image.asset('assets/store/icon_512.png', width: 88, cacheWidth: 352),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'BoScanner',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall,
          ),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_version.isNotEmpty) Text('Phiên bản $_version', style: muted),
              if (widget.updater case final u? when u.enabled)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    textStyle: theme.textTheme.labelMedium,
                  ),
                  onPressed: _checking ? null : () => _checkUpdate(u),
                  child: Text(_checking ? 'Đang kiểm tra…' : 'Kiểm tra cập nhật'),
                ),
            ],
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => FeedbackDialog(version: _version),
            ),
            icon: const Icon(Icons.feedback_outlined),
            label: const Text('Gửi phản hồi'),
          ),
          const SizedBox(height: 20),
          Text('Liên hệ nhà phát triển', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Card.outlined(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.phone_outlined),
                  title: const Text(developerPhone),
                  subtitle: const Text('Điện thoại'),
                  onTap: () => _contact(Uri.parse('tel:$developerPhone'), developerPhone),
                  onLongPress: () => _copy(developerPhone),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.mail_outline),
                  title: const Text(developerEmail),
                  subtitle: const Text('Email'),
                  onTap: () =>
                      _contact(Uri.parse('mailto:$developerEmail'), developerEmail),
                  onLongPress: () => _copy(developerEmail),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Takes the message and hands it to the user's mail app, where they send it.
class FeedbackDialog extends StatefulWidget {
  const FeedbackDialog({super.key, this.version = ''});
  final String version;
  @override
  State<FeedbackDialog> createState() => _FeedbackDialogState();
}

class _FeedbackDialogState extends State<FeedbackDialog> {
  final _text = TextEditingController();
  bool _noMailApp = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final opened = await _open(
      feedbackMail(
        _text.text,
        version: widget.version,
        system:
            '${Platform.isIOS ? 'iOS' : 'Android'} ${Platform.operatingSystemVersion}',
      ),
    );
    if (!mounted) return;
    // Without a mail app the dialog stays, so the text is not lost.
    opened ? Navigator.pop(context) : setState(() => _noMailApp = true);
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: '$developerEmail\n\n${_text.text}'));
    if (!mounted) return;
    showMessage(context, 'Đã sao chép email và nội dung');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Gửi phản hồi'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _text,
          autofocus: true,
          minLines: 4,
          maxLines: 6,
          maxLength: 1000,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'Lỗi gặp phải hoặc điều bạn muốn cải thiện',
            border: OutlineInputBorder(),
          ),
        ),
        Text(
          _noMailApp
              ? 'Máy chưa có ứng dụng email. Hãy sao chép nội dung và gửi tới $developerEmail.'
              : 'Ứng dụng email sẽ mở ra để bạn kiểm tra và bấm gửi.',
          style: TextStyle(
            fontSize: 13,
            color: _noMailApp
                ? Theme.of(context).colorScheme.error
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Hủy')),
      ListenableBuilder(
        listenable: _text,
        builder: (_, _) => FilledButton(
          onPressed: _text.text.trim().isEmpty ? null : (_noMailApp ? _copy : _send),
          child: Text(_noMailApp ? 'Sao chép' : 'Tiếp tục'),
        ),
      ),
    ],
  );
}
