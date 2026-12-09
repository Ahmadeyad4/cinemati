import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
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

  /// مكان ملف الـ APK المحمّل لهذي النسخة
  static Future<File> apkFile(UpdateInfo u) async {
    final dir = await getTemporaryDirectory();
    return File('${dir.path}/cinemati-${u.version}.apk');
  }

  /// يفتح شاشة تثبيت أندرويد للملف المحمّل. يرجع null لو انفتحت، أو نص الخطأ
  static Future<String?> install(UpdateInfo u) async {
    final file = await apkFile(u);
    if (!await file.exists()) return 'ملف التحديث مو موجود، نزّله من جديد';
    final r = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
    if (r.type == ResultType.done) return null;
    // التثبيت المباشر ما اشتغل: نفتح الرابط بالمتصفح كاحتياط
    try {
      await launchUrl(Uri.parse(u.url), mode: LaunchMode.externalApplication);
      return 'تعذر فتح شاشة التثبيت (${r.message}). فتحنا الرابط بالمتصفح، نزّل الملف وثبّته منه';
    } catch (_) {
      return 'تعذر فتح شاشة التثبيت: ${r.message}';
    }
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
}

/// تحميل التحديث بالخلفية مع تحكم: إيقاف مؤقت / استمرار / إيقاف.
/// الملف الجزئي يبقى على القرص دايماً والتحميل يكمل منه (Range)، فالنت الضعيف أو الإيقاف ما يرجّع من الصفر.
class UpdateDownload {
  final UpdateInfo info;
  UpdateDownload(this.info);

  final progress = ValueNotifier<double?>(null);
  final status = ValueNotifier<String>('جاري البدء...');
  final paused = ValueNotifier<bool>(false);
  bool _cancelled = false;
  http.Client? _client;
  Completer<void>? _wake;

  bool get cancelled => _cancelled;

  void pause() {
    if (paused.value || _cancelled) return;
    paused.value = true;
    status.value = 'متوقف مؤقتاً';
    _client?.close(); // يقطع الاتصال الحالي، والجزء المحمّل يبقى
  }

  void resume() {
    if (!paused.value) return;
    paused.value = false;
    status.value = 'جاري الاستكمال...';
    _wake?.complete();
  }

  /// إيقاف: ما نحذف الملف الجزئي، فالمرة الجاية يكمل من نفس المكان
  void cancel() {
    _cancelled = true;
    _client?.close();
    _wake?.complete();
  }

  Future<void> _waitResume() {
    _wake = Completer<void>();
    return _wake!.future;
  }

  /// يحمّل الملف فقط (التثبيت يصير لما المستخدم يضغط). يرجع null لو اكتمل التحميل، 'cancelled' لو أُوقف، أو نص الخطأ
  Future<String?> run() async {
    try {
      final u = info;
      final file = await Updater.apkFile(u);
      final total = u.size ?? 0;
      if (total > 0 && await file.exists() && await file.length() > total) await file.delete();

      var attempt = 0;
      var lastPct = -1;
      while (true) {
        if (_cancelled) return 'cancelled';
        if (paused.value) {
          await _waitResume();
          continue;
        }
        final got = await file.exists() ? await file.length() : 0;
        if (total > 0 && got >= total) break;

        final client = http.Client();
        _client = client;
        try {
          final req = http.Request('GET', Uri.parse(u.url));
          if (got > 0) req.headers['Range'] = 'bytes=$got-';
          final resp = await client.send(req).timeout(const Duration(seconds: 30));
          if (resp.statusCode == 416) {
            // الملف الجزئي غير صالح: نبدأ من جديد
            await file.delete();
            continue;
          }
          if (resp.statusCode != 200 && resp.statusCode != 206) {
            return 'فشل التحميل (${resp.statusCode})';
          }
          var mode = FileMode.append;
          var base = got;
          if (resp.statusCode == 200 && got > 0) {
            base = 0; // السيرفر تجاهل Range
            mode = FileMode.write;
          }
          final len = total > 0 ? total : (base + (resp.contentLength ?? 0));
          status.value = 'جاري التحميل';
          attempt = 0;
          final sink = file.openWrite(mode: mode);
          var read = base;
          try {
            await for (final chunk in resp.stream.timeout(const Duration(seconds: 30))) {
              if (paused.value || _cancelled) break;
              sink.add(chunk);
              read += chunk.length;
              if (len > 0) {
                final pct = (read * 100 ~/ len).clamp(0, 100);
                if (pct != lastPct) {
                  lastPct = pct;
                  progress.value = pct / 100;
                }
              }
            }
            await sink.flush();
          } finally {
            await sink.close();
          }
          if (total == 0 && !paused.value && !_cancelled) break; // ما نعرف الحجم: نعتبره اكتمل
        } catch (_) {
          if (paused.value || _cancelled) continue;
          // نت ضعيف أو انقطع: نعيد ونكمل من نفس المكان، بدون حد للمحاولات
          attempt++;
          status.value = 'الاتصال ضعيف... إعادة المحاولة';
          await Future.delayed(Duration(seconds: math.min(2 * attempt, 10)));
        } finally {
          client.close();
          _client = null;
        }
      }
      if (_cancelled) return 'cancelled';
      if (total > 0 && await file.length() != total) {
        await file.delete();
        return 'التحميل تالف، جرّب مرة ثانية';
      }
      progress.value = 1;
      status.value = 'جاهز للتثبيت';
      return null;
    } catch (e) {
      return 'فشل التحديث: $e';
    }
  }
}
