import 'package:hive_flutter/hive_flutter.dart';

/// إعدادات بسيطة محفوظة محلياً
class SettingsStore {
  static late Box _box;

  static Future<void> init() async {
    _box = await Hive.openBox('settings');
  }

  static double get subtitleSize => (_box.get('subSize', defaultValue: 34.0) as num).toDouble();
  static Future<void> setSubtitleSize(double v) => _box.put('subSize', v);

  /// وضع عرض الفيديو: 0 = كامل (أشرطة سوداء) | 1 = ملء الشاشة (قص) | 2 = تمديد
  static int get videoFit => (_box.get('videoFit', defaultValue: 1) as num).toInt();
  static Future<void> setVideoFit(int v) => _box.put('videoFit', v);

  /// تخطي المشاهد: تشغيل + التصنيفات المفعّلة (مشاهدك اليدوية تُتخطى دائماً)
  static bool get skipOn => _box.get('skipOn', defaultValue: true) as bool;
  static Future<void> setSkipOn(bool v) => _box.put('skipOn', v);
  static List<String> get skipCats =>
      ((_box.get('skipCats') as List?) ?? const ['sex', 'nudity']).cast<String>();
  static Future<void> setSkipCats(List<String> v) => _box.put('skipCats', v);

  /// مظهر الترجمة
  static int get subColor => (_box.get('subColor', defaultValue: 0) as num).toInt();
  static Future<void> setSubColor(int v) => _box.put('subColor', v);
  static int get subBg => (_box.get('subBg', defaultValue: 1) as num).toInt(); // 0 بدون | 1 شفافة | 2 سوداء
  static Future<void> setSubBg(int v) => _box.put('subBg', v);
  static bool get subOutline => _box.get('subOutline', defaultValue: false) as bool;
  static Future<void> setSubOutline(bool v) => _box.put('subOutline', v);
  static bool get subBold => _box.get('subBold', defaultValue: false) as bool;
  static Future<void> setSubBold(bool v) => _box.put('subBold', v);

  /// فحص المشاهد تلقائياً بعد اكتمال تنزيل فيلم
  static bool get autoScanAfterDownload => _box.get('autoScanDl', defaultValue: true) as bool;
  static Future<void> setAutoScanAfterDownload(bool v) => _box.put('autoScanDl', v);

  /// تنزيل بالواي فاي فقط
  static bool get wifiOnly => _box.get('wifiOnly', defaultValue: false) as bool;
  static Future<void> setWifiOnly(bool v) => _box.put('wifiOnly', v);

  /// حد رفع التورنت بـ KB/s: -1 بدون حد، 0 أدنى حد (تقريباً إيقاف)
  static int get uploadLimitKb => (_box.get('uploadKb', defaultValue: -1) as num).toInt();
  static Future<void> setUploadLimitKb(int v) => _box.put('uploadKb', v);

  /// تنزيل تسلسلي (من أول الملف لآخره) للمشاهدة أثناء التنزيل
  static bool get sequentialDownload => _box.get('sequential', defaultValue: false) as bool;
  static Future<void> setSequentialDownload(bool v) => _box.put('sequential', v);

  /// لغة الترجمة المفضلة (ara / eng / رمز لغة آخر / off = بدون ترجمة تلقائية)
  static String get subtitleLang => _box.get('subLang', defaultValue: 'ara') as String;
  static Future<void> setSubtitleLang(String v) => _box.put('subLang', v);

  /// لغة الترجمة الثانية (تنفعّل لحالها وتنحفظ مع الفيلم المنزّل). off = بدون
  static String get subtitleLang2 => _box.get('subLang2', defaultValue: 'off') as String;
  static Future<void> setSubtitleLang2(String v) => _box.put('subLang2', v);

  /// لغة واجهة التطبيق: ar / en / ckb / tr / fr
  static String get appLang => _box.get('appLang', defaultValue: 'ar') as String;
  static Future<void> setAppLang(String v) => _box.put('appLang', v);

  /// تحديث التطبيق
  static String get skippedVersion => _box.get('skipVersion', defaultValue: '') as String;
  static Future<void> setSkippedVersion(String v) => _box.put('skipVersion', v);
  /// تنبيه الحلقات الجديدة (مغلق افتراضياً، المستخدم يفعّله من "حسابي")
  static bool get episodeAlerts => _box.get('episodeAlerts', defaultValue: false) as bool;
  static Future<void> setEpisodeAlerts(bool v) => _box.put('episodeAlerts', v);

  static int get lastUpdateCheck => (_box.get('lastUpdateCheck', defaultValue: 0) as num).toInt();
  static Future<void> setLastUpdateCheck(int v) => _box.put('lastUpdateCheck', v);

  /// الحساب (محلي على الجهاز): الاسم ومسار الصورة
  static String get profileName => _box.get('profileName', defaultValue: '') as String;
  static Future<void> setProfileName(String v) => _box.put('profileName', v);
  static String get profilePhoto => _box.get('profilePhoto', defaultValue: '') as String;
  static Future<void> setProfilePhoto(String v) => _box.put('profilePhoto', v);

  /// تنبيه التورنت (يظهر مرة وحدة)
  static bool get torrentNoticeSeen => _box.get('torrentNotice', defaultValue: false) as bool;
  static Future<void> setTorrentNoticeSeen() => _box.put('torrentNotice', true);
}
