import 'package:flutter/material.dart';

import '../sync/sync_service.dart';
import '../utils/app_events.dart';

/// Плашка состояния синхронизации: сколько изменений ждёт отправки
/// и не было ли ошибки. Видна только когда есть что показать.
class SyncStatusBanner extends StatefulWidget {
  const SyncStatusBanner({super.key});

  @override
  State<SyncStatusBanner> createState() => _SyncStatusBannerState();
}

class _SyncStatusBannerState extends State<SyncStatusBanner> {
  int _pending = 0;
  String? _error;
  bool _busy = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    AppEvents.dataVersion.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    AppEvents.dataVersion.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final pending = await SyncService.pendingChanges();
      final error = await SyncService.lastError();
      if (!mounted) return;
      setState(() {
        _pending = pending;
        _error = error;
        _loaded = true;
      });
    } catch (_) {
      // без базы/облака просто не показываем плашку
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _retry() async {
    setState(() => _busy = true);
    try {
      await SyncService.deferred.retryNow();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    if (_pending == 0 && _error == null) return const SizedBox.shrink();

    final isError = _error != null;
    final color = isError ? Colors.red.shade50 : Colors.orange.shade50;
    final border = isError ? Colors.red.shade200 : Colors.orange.shade200;
    final text = isError
        ? 'Синхронизация не удалась: $_error'
        : 'Ждут отправки: $_pending. Данные сохранены на телефоне.';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.cloud_off : Icons.cloud_upload_outlined,
            color: isError ? Colors.red.shade700 : Colors.orange.shade800,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                color: isError ? Colors.red.shade900 : Colors.orange.shade900,
              ),
            ),
          ),
          if (_busy)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            TextButton(
              onPressed: _retry,
              child: const Text('Повторить'),
            ),
        ],
      ),
    );
  }
}
