import 'dart:async';

import 'package:flutter/material.dart';

import '../update/updater.dart';

/// Announces new versions on top of [child], the home screen. While another
/// screen is open the announcement waits, so that it never interrupts a scan.
class UpdateGate extends StatefulWidget {
  const UpdateGate({super.key, required this.updater, required this.child});
  final Updater updater;
  final Widget child;
  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> with WidgetsBindingObserver {
  ModalRoute<Object?>? _route;
  Timer? _timer;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.updater.addListener(_plan);
    widget.updater.check();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also called when another screen opens or closes above this one.
    _route = ModalRoute.of(context);
    _plan();
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.updater.removeListener(_plan);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) widget.updater.resumed();
  }

  void _plan() {
    if (_open || widget.updater.release == null || _route?.isCurrent != true) return;
    // The home screen shows briefly between two steps of a scan.
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 700), _show);
  }

  Future<void> _show() async {
    if (!mounted || _open) return;
    if (widget.updater.release == null || _route?.isCurrent != true) return;
    _open = true;
    await showUpdateDialog(context, widget.updater);
    _open = false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Offers the version found by [updater]. Closing it puts the update off.
Future<void> showUpdateDialog(BuildContext context, Updater updater) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(updater),
  );
  updater.postpone();
}

class _UpdateDialog extends StatelessWidget {
  const _UpdateDialog(this.updater);
  final Updater updater;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updater,
    builder: (context, _) {
      final r = updater.release;
      // Only while the dialog fades out.
      if (r == null) return const SizedBox();
      final colors = Theme.of(context).colorScheme;
      final status = updater.status;
      final percent = ((updater.progress ?? 0) * 100).floor();
      return PopScope(
        canPop: !updater.forced,
        child: AlertDialog(
          scrollable: true,
          title: Text(updater.forced ? 'Cần cập nhật ứng dụng' : 'Có phiên bản mới'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Text('Phiên bản mới: ${r.versionName}'),
              if (updater.forced)
                Text(
                  'Phiên bản hiện tại không còn được hỗ trợ. '
                  'Vui lòng cập nhật để tiếp tục sử dụng.',
                  style: TextStyle(color: colors.error),
                ),
              if (r.notes.isNotEmpty) Text(r.notes),
              if (status == UpdateStatus.downloading) ...[
                LinearProgressIndicator(value: updater.progress),
                Text(
                  updater.progress == null
                      ? 'Đang tải xuống…'
                      : 'Đang tải xuống… $percent%',
                ),
              ],
              if (status == UpdateStatus.needPermission)
                const Text(
                  'Hãy cho phép BoScanner cài đặt ứng dụng trong màn hình '
                  'vừa mở, rồi quay lại đây.',
                ),
              if (status == UpdateStatus.failed)
                Text(
                  'Cập nhật thất bại. ${updater.error}',
                  style: TextStyle(color: colors.error),
                ),
            ],
          ),
          actions: [
            if (!updater.forced)
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Để sau'),
              ),
            FilledButton(
              onPressed: status == UpdateStatus.downloading ? null : updater.update,
              child: Text(switch (status) {
                UpdateStatus.failed => 'Thử lại',
                UpdateStatus.needPermission || UpdateStatus.readyToInstall => 'Cài đặt',
                _ => 'Cập nhật',
              }),
            ),
          ],
        ),
      );
    },
  );
}
