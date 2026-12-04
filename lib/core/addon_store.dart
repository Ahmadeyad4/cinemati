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

  /// دفتر الإضافات: روابط يحفظها المستخدم بنفسه مع اسم وملاحظة
  static List<Map<String, String>> get saved => [
        for (final x in (_box.get('saved', defaultValue: <dynamic>[]) as List))
          {for (final e in (x as Map).entries) e.key.toString(): e.value.toString()}
      ];

  static Future<void> saveNote({required String name, required String url, String note = ''}) async {
    final list = saved..removeWhere((x) => x['url'] == url);
    list.add({'name': name, 'url': url, 'note': note});
    await _box.put('saved', list);
  }

  static Future<void> removeNote(String url) async {
    final list = saved..removeWhere((x) => x['url'] == url);
    await _box.put('saved', list);
  }
}
