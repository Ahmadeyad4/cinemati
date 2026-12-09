import 'dart:io';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'l10n.dart';

/// خدمة مقدمة (Foreground Service) بأندرويد: تخلي التطبيق شغال بالخلفية
/// حتى يكمل تنزيل التورنت، وتعرض إشعار بالتقدم.
class DownloadForeground {
  static bool _inited = false;
  static bool _running = false;
  static bool _starting = false;
  static bool scanning = false; // فحص المشاهد شغال: لا توقف الخدمة حتى لو خلصت التنزيلات

  static void _init() {
    if (_inited) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'cinemati_torrent',
        channelName: tr('تنزيل التورنت'),
        channelDescription: tr('يبقي تنزيل التورنت شغال بالخلفية'),
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
    _inited = true;
  }

  /// يشغّل الخدمة لو مو شغالة، أو يحدّث نص الإشعار
  static Future<void> update(String text) async {
    if (!Platform.isAndroid || _starting) return;
    try {
      _init();
      if (!_running) {
        _starting = true;
        await FlutterForegroundTask.startService(
          serviceId: 4711,
          notificationTitle: tr('سينماتي'),
          notificationText: tr(text),
        );
        _running = true;
        _starting = false;
      } else {
        await FlutterForegroundTask.updateService(notificationText: tr(text));
      }
    } catch (_) {
      _starting = false;
    }
  }

  /// فحص المشاهد بالخلفية: نبقي الخدمة شغالة حتى لا يجمّد أندرويد التطبيق
  static Future<void> startScan(String text) async {
    scanning = true;
    await update(text);
  }

  static Future<void> updateScan(String text) async {
    if (scanning) await update(text);
  }

  static Future<void> endScan() async {
    scanning = false;
    await stop(); // لو كو تنزيلات شغالة، دورة التنزيل ترجّع الخدمة بعد ثواني
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid || !_running || scanning) return;
    _running = false;
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {}
  }
}
