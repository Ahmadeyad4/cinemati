import 'package:hive_flutter/hive_flutter.dart';

/// حفظ روابط الإضافات محلياً
class AddonStore {
  static late Box _box;

  static Future<void> init() async {
    await Hive.initFlutter();
    _box = await Hive.openBox('addons');
  }

  static List<String> get urls => List<String>.from(_box.get('urls', defaultValue: <String>[]));

  static Future<void> add(String url) async {
    final list = urls;
    if (!list.contains(url)) list.add(url);
    await _box.put('urls', list);
  }

  static Future<void> remove(String url) async {
    final list = urls..remove(url);
    await _box.put('urls', list);
  }
}
