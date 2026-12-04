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
}
