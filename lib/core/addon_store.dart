import 'package:hive_flutter/hive_flutter.dart';

/// حفظ روابط الإضافات محلياً
class AddonStore {
  static late Box _box;

  static Future<void> init() async {
    await Hive.initFlutter();
    _box = await Hive.openBox('addons');
  }

  static List<String> get urls => List<String>.from(_box.get('urls', defaultValue: <String>[]));

  static Future<void> add(String url, {String? name}) async {
    final list = urls;
    if (!list.contains(url)) list.add(url);
    await _box.put('urls', list);
    if (name != null && name.isNotEmpty) await setName(url, name);
  }

  static Future<void> remove(String url) async {
    final list = urls..remove(url);
    await _box.put('urls', list);
    final n = names..remove(url);
    await _box.put('names', n);
  }

  /// أسماء الإضافات المثبّتة (الرابط -> الاسم) حتى تظهر بالقائمة
  static Map<String, String> get names => {
        for (final e in ((_box.get('names', defaultValue: <dynamic, dynamic>{}) as Map).entries))
          e.key.toString(): e.value.toString()
      };

  static String? nameOf(String url) => names[url];

  static Future<void> setName(String url, String name) async {
    final n = names..[url] = name;
    await _box.put('names', n);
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
