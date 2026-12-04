import 'package:hive_flutter/hive_flutter.dart';

/// إعدادات بسيطة محفوظة محلياً
class SettingsStore {
  static late Box _box;

  static Future<void> init() async {
    _box = await Hive.openBox('settings');
  }

  static double get subtitleSize => (_box.get('subSize', defaultValue: 34.0) as num).toDouble();
  static Future<void> setSubtitleSize(double v) => _box.put('subSize', v);

  /// تنزيل بالواي فاي فقط
  static bool get wifiOnly => _box.get('wifiOnly', defaultValue: false) as bool;
  static Future<void> setWifiOnly(bool v) => _box.put('wifiOnly', v);

  /// حد رفع التورنت بـ KB/s: -1 بدون حد، 0 أدنى حد (تقريباً إيقاف)
  static int get uploadLimitKb => (_box.get('uploadKb', defaultValue: -1) as num).toInt();
  static Future<void> setUploadLimitKb(int v) => _box.put('uploadKb', v);

  /// تنزيل تسلسلي (من أول الملف لآخره) للمشاهدة أثناء التنزيل
  static bool get sequentialDownload => _box.get('sequential', defaultValue: false) as bool;
  static Future<void> setSequentialDownload(bool v) => _box.put('sequential', v);

  /// تنبيه التورنت (يظهر مرة وحدة)
  static bool get torrentNoticeSeen => _box.get('torrentNotice', defaultValue: false) as bool;
  static Future<void> setTorrentNoticeSeen() => _box.put('torrentNotice', true);
}
