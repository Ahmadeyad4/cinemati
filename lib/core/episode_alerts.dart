import 'dart:io';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'settings_store.dart';
import 'trakt.dart';
import 'l10n.dart';

/// تنبيه الحلقات الجديدة.
/// نسحب تقويم Trakt (٣٠ يوم قدام) والتطبيق مفتوح، ونجدول إشعار محلي لكل حلقة وقت نزولها.
/// هذا يشتغل حتى والتطبيق مسكّر بدون مهمة خلفية (المهمة الخلفية ما تكدر توصل لتوكن Trakt لأنه محفوظ بـ Hive).
/// الجدولة تتجدد كل ما يفتح التطبيق، فاللي ينزل بعد آخر فتح بأكثر من ٣٠ يوم ما ينبّه عنه.
class EpisodeAlerts {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _inited = false;
  static const _baseId = 20000; // المعرّفات 20000..20099 محجوزة لهذا النوع
  static const _maxItems = 60;

  static Future<void> _init() async {
    if (_inited) return;
    await _plugin.initialize(
      const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
    );
    _inited = true;
  }

  static Future<void> _cancelAll() async {
    final pending = await _plugin.pendingNotificationRequests();
    for (final p in pending) {
      if (p.id >= _baseId && p.id < _baseId + 100) await _plugin.cancel(p.id);
    }
  }

  /// عند تشغيل المفتاح: صلاحية الإشعارات ثم جدولة. يرجع false إذا ما انمنحت الصلاحية.
  static Future<bool> enable() async {
    if (!Platform.isAndroid) return false;
    try {
      await _init();
      final granted = await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      if (granted == false) return false;
      await sync();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> disable() async {
    if (!Platform.isAndroid) return;
    try {
      await _init();
      await _cancelAll();
    } catch (_) {}
  }

  /// يسحب التقويم ويعيد الجدولة (يُستدعى عند فتح التطبيق إذا المفتاح مشغّل)
  static Future<void> sync() async {
    if (!Platform.isAndroid || !Trakt.loggedIn || !SettingsStore.episodeAlerts) return;
    try {
      await _init();
      final items = await Trakt.calendar(days: 30, onePerShow: false);
      await _cancelAll();
      final now = DateTime.now();
      var n = 0;
      for (final it in items) {
        if (n >= _maxItems) break;
        var at = it.airs.toLocal();
        // ما نصحّي أحد بنص الليل: اللي ينزل قبل الساعة 9 الصبح ينبّه الساعة 9
        if (at.hour < 9) at = DateTime(at.year, at.month, at.day, 9);
        if (!at.isAfter(now)) continue;
        await _plugin.zonedSchedule(
          _baseId + n,
          tr('حلقة جديدة: ${it.show.title}'),
          tr('نزلت الحلقة ${it.number} من الموسم ${it.season}'),
          // نمرّر الوقت كلحظة مطلقة (UTC) فما نحتاج نعرف المنطقة الزمنية للجهاز
          tz.TZDateTime.from(at.toUtc(), tz.UTC),
          NotificationDetails(
            android: AndroidNotificationDetails(
              'cinemati_episodes',
              tr('حلقات جديدة'),
              channelDescription: tr('إشعار لما تنزل حلقة جديدة من مسلسلاتك'),
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
        n++;
      }
    } catch (_) {}
  }
}
