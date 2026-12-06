import 'trakt.dart';

/// وضع "الاعتماد الكامل على Trakt" + واجهة موحّدة لإدارة القوائم (الطلبات نفسها بداخل Trakt).
class TraktManage {
  static const _kOnly = 'uiTraktOnly';

  /// وضع "الرئيسية كلها من Trakt" (بدون TMDB وكتالوجات الإضافات)
  static bool get traktOnly => TraktStore.getRaw(_kOnly) == '1';

  static Future<void> setTraktOnly(bool v) => TraktStore.putRaw(_kOnly, v ? '1' : '');

  static Future<void> createList(String name, {String description = '', bool isPrivate = true}) =>
      Trakt.createList(name, description: description, isPrivate: isPrivate);

  static Future<void> updateList(int id, {required String name, String description = '', bool isPrivate = true}) =>
      Trakt.updateList(id, name: name, description: description, isPrivate: isPrivate);

  static Future<void> deleteList(int id) => Trakt.deleteList(id);

  static Future<void> removeFromList(int listId, TraktEntry e) => Trakt.removeFromList(listId, e);
}
