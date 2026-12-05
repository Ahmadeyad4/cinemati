import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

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

  /// يحمّل الـ APK بنفسنا (بدون مكتبة ota_update اللي كانت تنهار) ويفتح شاشة التثبيت.
  /// يرجع null لو انفتحت شاشة التثبيت، أو نص الخطأ.
  static Future<String?> install(UpdateInfo u, void Function(double? progress) onProgress) async {
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/cinemati-${u.version}.apk');
      if (await file.exists()) await file.delete();

      // تحميل قابل للاستكمال: لو انقطع الاتصال نعيد ونكمل من نفس المكان (حتى 8 محاولات)
      final total0 = u.size ?? 0;
      var got = 0, lastPct = -1, attempt = 0;
      Object? lastErr;
      while (true) {
        if (total0 > 0 && got >= total0) break;
        if (++attempt > 8) return 'فشل التحميل بسبب الاتصال: $lastErr';
        final client = http.Client();
        try {
          final req = http.Request('GET', Uri.parse(u.url));
          if (got > 0) req.headers['Range'] = 'bytes=$got-';
          final resp = await client.send(req).timeout(const Duration(seconds: 30));
          if (resp.statusCode != 200 && resp.statusCode != 206) {
            return 'فشل التحميل (${resp.statusCode})';
          }
          var mode = FileMode.append;
          if (resp.statusCode == 200 && got > 0) {
            // السيرفر تجاهل Range: نبدأ من الصفر
            got = 0;
            mode = FileMode.write;
          }
          final total = total0 > 0 ? total0 : (got + (resp.contentLength ?? 0));
          final sink = file.openWrite(mode: mode);
          try {
            await for (final chunk in resp.stream.timeout(const Duration(seconds: 30))) {
              sink.add(chunk);
              got += chunk.length;
              if (total > 0) {
                final pct = (got * 100 ~/ total).clamp(0, 100);
                if (pct != lastPct) {
                  lastPct = pct;
                  onProgress(pct / 100);
                }
              }
            }
          } finally {
            await sink.close();
          }
          if (total0 == 0) break; // ما نعرف الحجم: نعتبره اكتمل
        } catch (e) {
          lastErr = e;
          await Future.delayed(const Duration(seconds: 2));
        } finally {
          client.close();
        }
      }
      if (total0 > 0 && await file.length() != total0) {
        return 'التحميل ما اكتمل، جرّب مرة ثانية';
      }

      final r = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
      if (r.type == ResultType.done) return null;
      // التثبيت المباشر ما اشتغل: نفتح الرابط بالمتصفح كاحتياط
      try {
        await launchUrl(Uri.parse(u.url), mode: LaunchMode.externalApplication);
        return 'تعذر فتح شاشة التثبيت (${r.message}). فتحنا الرابط بالمتصفح، نزّل الملف وثبّته منه';
      } catch (_) {
        return 'تعذر فتح شاشة التثبيت: ${r.message}';
      }
    } catch (e) {
      return 'فشل التحديث: $e';
    }
  }
}
