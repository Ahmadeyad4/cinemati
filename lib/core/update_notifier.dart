import 'dart:io';
import 'dart:ui';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';
import 'updater.dart';
import 'l10n.dart';

const _taskName = 'cinemati_update_check';

/// نقطة دخول المهمة الدورية بالخلفية (تشتغل حتى والتطبيق مسكّر)
@pragma('vm:entry-point')
void updateCallbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      await UpdateNotifier.backgroundCheck();
    } catch (_) {}
    return true;
  });
}

/// إشعار "اكو تحديث": مهمة بالخلفية كل ~6 ساعات تفحص GitHub Releases،
/// وإذا فيه نسخة أحدث (ما نبهنا عنها قبل) تطلع إشعار. الضغط عليه يفتح التطبيق ويعرض نافذة التحديث.
///
/// الحالة تنحفظ بملفات نصية صغيرة (مو Hive) لأن Hive ما يشتغل بأمان من عملية ثانية.
class UpdateNotifier {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static const _notifId = 7001;

  static Future<void> _initPlugin() => _plugin.initialize(
        const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      );

  /// يُستدعى مرة عند تشغيل التطبيق: صلاحية الإشعارات + تسجيل المهمة الدورية
  static Future<void> setup() async {
    if (!Platform.isAndroid || Updater.isDevBuild || !Updater.configured) return;
    try {
      await saveLang(L10n.lang);
      await _initPlugin();
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      await Workmanager().initialize(updateCallbackDispatcher);
      await Workmanager().registerPeriodicTask(
        _taskName,
        _taskName,
        frequency: const Duration(hours: 6),
        constraints: Constraints(networkType: NetworkType.connected),
      );
    } catch (_) {}
  }

  // ── حالة بسيطة بملفات ──
  static Future<File> _file(String name) async {
    final d = await getApplicationSupportDirectory();
    return File('${d.path}/update_$name.txt');
  }

  static Future<String> _read(String name) async {
    try {
      final f = await _file(name);
      return await f.exists() ? (await f.readAsString()).trim() : '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> _write(String name, String v) async {
    try {
      await (await _file(name)).writeAsString(v);
    } catch (_) {}
  }

  /// لغة التطبيق تنحفظ بملف حتى تقرأها مهمة الخلفية (ما تقدر تقرأ Hive)
  static Future<void> saveLang(String code) => _write('lang', code);

  static Future<void> _loadLang() async {
    final c = await _read('lang');
    if (L10n.codes.contains(c)) L10n.notifier.value = c;
  }

  /// المستخدم شاف هذي النسخة بالتطبيق (نافذة التحديث): ما ننبهه عنها بإشعار
  static Future<void> markSeen(String version) => _write('notified', version);

  /// هل الخلفية نبّهت عن تحديث ولسا المستخدم ما فتح التطبيق؟ (ونمسح العلامة)
  static Future<bool> takePending() async {
    if ((await _read('pending')).isEmpty) return false;
    try {
      await (await _file('pending')).delete();
    } catch (_) {}
    return true;
  }

  /// فحص بالخلفية: يطلع إشعار مرة وحدة لكل نسخة
  static Future<void> backgroundCheck() async {
    DartPluginRegistrant.ensureInitialized();
    if (Updater.isDevBuild || !Updater.configured) return;
    final info = await Updater.check();
    if (info == null) return;
    if (await _read('notified') == info.version) return;

    await _loadLang();
    await _initPlugin();
    await _plugin.show(
      _notifId,
      tr('اكو تحديث جديد لسينماتي'),
      tr('النسخة ${info.version} جاهزة، اضغط للتحديث'),
      NotificationDetails(
        android: AndroidNotificationDetails(
          'cinemati_update',
          tr('تحديثات التطبيق'),
          channelDescription: tr('إشعار عند صدور نسخة جديدة من التطبيق'),
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
    await _write('notified', info.version);
    await _write('pending', info.version);
  }
}
