import 'dart:io';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

/// خدمة مقدمة (Foreground Service) بأندرويد: تخلي التطبيق شغال بالخلفية
/// حتى يكمل تنزيل التورنت، وتعرض إشعار بالتقدم.
class DownloadForeground {
  static bool _inited = false;
  static bool _running = false;
  static bool _starting = false;

  static void _init() {
    if (_inited) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'cinemati_torrent',
        channelName: 'تنزيل التورنت',
        channelDescription: 'يبقي تنزيل التورنت شغال بالخلفية',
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
          notificationTitle: 'سينماتي',
          notificationText: text,
        );
        _running = true;
        _starting = false;
      } else {
        await FlutterForegroundTask.updateService(notificationText: text);
      }
    } catch (_) {
      _starting = false;
    }
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid || !_running) return;
    _running = false;
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {}
  }
}
