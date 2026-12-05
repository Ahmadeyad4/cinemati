import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';

class UpdateInfo {
  final String version; // مثل 1.2.5.6
  final String notes;
  final String url; // رابط ملف APK
  final int? size;
  const UpdateInfo({required this.version, required this.notes, required this.url, this.size});
}

/// تحديث التطبيق من داخله: يفحص آخر إصدار على GitHub Releases، يحمّل الـ APK، ويفتح شاشة التثبيت.
class Updater {
  /// رقم النسخة الحالية، يحطه البناء (CI) من اسم التاغ: v1.2.5.6 ← 1.2.5.6
  static const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '0.0.0.0');

  /// مستودع GitHub بصيغة owner/name، يحطه البناء تلقائياً
  static const _repo = String.fromEnvironment('UPDATE_REPO');

  static bool get configured => _repo.isNotEmpty;

  /// بناء تجريبي (ما انبنى من تاغ إصدار): ما نفحص التحديث تلقائياً
  static bool get isDevBuild => appVersion == '0.0.0.0';

  static List<int> _parts(String v) {
    final core = v.split('-').first;
    final nums = RegExp(r'\d+').allMatches(core).map((m) => int.parse(m.group(0)!)).toList();
    while (nums.length < 4) {
      nums.add(0);
    }
    return nums;
  }

  /// هل [candidate] أحدث من [current]؟ (يقارن 4 أرقام: 1.2.5.6)
  static bool isNewer(String candidate, String current) {
    final a = _parts(candidate), b = _parts(current);
    for (var i = 0; i < math.max(a.length, b.length); i++) {
      final x = i < a.length ? a[i] : 0;
      final y = i < b.length ? b[i] : 0;
      if (x != y) return x > y;
    }
    return false;
  }

  /// يرجع معلومات التحديث لو فيه نسخة أحدث وملف APK جاهز، وإلا null
  static Future<UpdateInfo?> check() async {
    if (!configured) return null;
    final r = await http
        .get(
          Uri.parse('https://api.github.com/repos/$_repo/releases/latest'),
          headers: {'Accept': 'application/vnd.github+json'},
        )
        .timeout(const Duration(seconds: 15));
    if (r.statusCode == 404) return null; // ما كو إصدارات بعد
    if (r.statusCode != 200) throw Exception('GitHub رجّع ${r.statusCode}');
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final tag = ((j['tag_name'] as String?) ?? '').replaceFirst(RegExp(r'^[vV]'), '');
    if (tag.isEmpty || !isNewer(tag, appVersion)) return null;
    String? url;
    int? size;
    for (final a in (j['assets'] as List? ?? const [])) {
      final m = a as Map<String, dynamic>;
      final name = ((m['name'] as String?) ?? '').toLowerCase();
      if (name.endsWith('.apk')) {
        url = m['browser_download_url'] as String?;
        size = (m['size'] as num?)?.toInt();
        break;
      }
    }
    if (url == null) return null; // الإصدار انعمل بس ملف APK لسه ما انرفع
    return UpdateInfo(
      version: tag,
      notes: ((j['body'] as String?) ?? '').trim(),
      url: url,
      size: size,
    );
  }

  /// يحمّل ويثبّت. يرجع null لو وصلنا لشاشة التثبيت، أو نص الخطأ.
  static Future<String?> install(UpdateInfo u, void Function(double? progress) onProgress) async {
    final done = Completer<String?>();
    void finish(String? v) {
      if (!done.isCompleted) done.complete(v);
    }

    try {
      OtaUpdate().execute(u.url, destinationFilename: 'cinemati-${u.version}.apk').listen(
        (e) {
          final st = e.status.toString();
          if (st.contains('PERMISSION')) {
            finish('اسمح لسينماتي بتثبيت التطبيقات من الإعدادات، ثم جرّب التحديث مرة ثانية');
          } else if (st.contains('ALREADY_RUNNING')) {
            finish('التحديث شغّال بالفعل');
          } else if (st.contains('ERROR') || st.contains('CANCELED')) {
            finish('فشل التحديث ($st)');
          } else if (st.contains('DOWNLOADING')) {
            final p = double.tryParse(e.value ?? '');
            onProgress(p == null ? null : p / 100);
          } else if (st.contains('INSTALL')) {
            finish(null); // انفتحت شاشة التثبيت
          }
        },
        onError: (Object e) => finish('فشل التحديث: $e'),
        onDone: () => finish(null),
      );
    } catch (e) {
      return 'فشل التحديث: $e';
    }
    return done.future;
  }
}
