import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'updater.dart';

enum UpdateState { idle, downloading, paused, ready, failed }

/// مدير تحديث التطبيق: ينزّل الـ APK بالخلفية والمستخدم يكمل استخدام التطبيق،
/// ويظهر التقدم ككارت داخل صفحة التنزيلات (مثل الأفلام والمسلسلات).
/// لما يخلص التحميل ما ينفتح التثبيت لحاله: المستخدم يضغط على الكارت ويثبّت.
/// الحالة تنحفظ بملف، فلو انسكّر التطبيق يرجع الكارت (جاهز أو يكمل من نفس المكان).
class UpdateManager extends ChangeNotifier {
  UpdateManager._();
  static final instance = UpdateManager._();

  /// يُستدعى لما يخلص التحميل (حتى يعرض التطبيق تنبيه صغير بأي صفحة)
  static void Function(UpdateInfo info)? onReady;

  UpdateInfo? info;
  UpdateState state = UpdateState.idle;
  double? progress;
  String status = '';
  UpdateDownload? _dl;

  bool get active => state != UpdateState.idle && info != null;

  /// هل التحديث لهذي النسخة موجود (ينزل / متوقف / جاهز)؟
  bool has(String version) => active && info!.version == version && state != UpdateState.failed;

  // ── حفظ الحالة ──
  Future<File> _stateFile() async {
    final d = await getApplicationSupportDirectory();
    return File('${d.path}/update_pending.json');
  }

  Future<void> _save(UpdateInfo u) async {
    try {
      await (await _stateFile()).writeAsString(jsonEncode({
        'version': u.version,
        'notes': u.notes,
        'url': u.url,
        'size': u.size,
      }));
    } catch (_) {}
  }

  Future<void> _clear() async {
    try {
      final f = await _stateFile();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<void> _deleteApk(UpdateInfo u) async {
    try {
      final f = await Updater.apkFile(u);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// عند تشغيل التطبيق: نسترجع تحديث كان نازل أو جاهز
  Future<void> init() async {
    if (!Platform.isAndroid) return;
    try {
      final f = await _stateFile();
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final u = UpdateInfo(
        version: j['version'] as String,
        notes: (j['notes'] as String?) ?? '',
        url: j['url'] as String,
        size: (j['size'] as num?)?.toInt(),
      );
      // التطبيق تحدّث أصلاً (أو صار أحدث): ننظف الملف والحالة
      if (!Updater.isDevBuild && !Updater.isNewer(u.version, Updater.appVersion)) {
        await _deleteApk(u);
        await _clear();
        return;
      }
      final apk = await Updater.apkFile(u);
      final have = await apk.exists() ? await apk.length() : 0;
      final total = u.size ?? 0;
      if (have == 0) {
        await _clear();
        return;
      }
      info = u;
      if (total > 0 && have == total) {
        state = UpdateState.ready;
        progress = 1;
        status = 'جاهز للتثبيت';
      } else {
        state = UpdateState.paused;
        progress = total > 0 ? (have / total).clamp(0.0, 1.0) : null;
        status = 'متوقف مؤقتاً';
      }
      notifyListeners();
    } catch (_) {}
  }

  /// يبدأ تنزيل التحديث بالخلفية (أو يكمل من الجزء المحمّل)
  Future<void> start(UpdateInfo u) async {
    if (has(u.version) && state != UpdateState.paused) return;
    if (info != null && info!.version != u.version) {
      _dl?.cancel();
      await _deleteApk(info!);
    }
    info = u;
    await _save(u);
    _begin(u);
  }

  void _begin(UpdateInfo u) {
    _dl?.cancel();
    final dl = UpdateDownload(u);
    _dl = dl;
    state = UpdateState.downloading;
    progress = dl.progress.value;
    status = dl.status.value;

    void sync() {
      if (_dl != dl) return;
      progress = dl.progress.value;
      status = dl.status.value;
      if (state == UpdateState.downloading || state == UpdateState.paused) {
        state = dl.paused.value ? UpdateState.paused : UpdateState.downloading;
      }
      notifyListeners();
    }

    dl.progress.addListener(sync);
    dl.status.addListener(sync);
    dl.paused.addListener(sync);
    notifyListeners();

    dl.run().then((err) {
      if (_dl != dl) return; // انلغى أو انبدل بنسخة ثانية
      if (err == null) {
        state = UpdateState.ready;
        progress = 1;
        status = 'جاهز للتثبيت';
        notifyListeners();
        onReady?.call(u);
      } else if (err == 'cancelled') {
        state = UpdateState.paused;
        status = 'متوقف مؤقتاً';
        notifyListeners();
      } else {
        state = UpdateState.failed;
        status = err;
        notifyListeners();
      }
    });
  }

  void pause() => _dl?.pause();

  void resume() {
    final u = info;
    if (u == null) return;
    // بعد إعادة تشغيل التطبيق ما كو تحميل شغال: نبدأ من جديد ويكمل من الجزء المحفوظ
    if (_dl == null || state == UpdateState.failed) {
      _begin(u);
    } else {
      _dl!.resume();
    }
  }

  /// يلغي التحديث ويحذف الملف
  Future<void> cancel() async {
    final u = info;
    _dl?.cancel();
    _dl = null;
    info = null;
    state = UpdateState.idle;
    progress = null;
    notifyListeners();
    if (u != null) await _deleteApk(u);
    await _clear();
  }

  /// يفتح شاشة التثبيت (لما المستخدم يضغط). يرجع نص الخطأ لو صار خطأ
  Future<String?> install() async {
    final u = info;
    if (u == null || state != UpdateState.ready) return null;
    return Updater.install(u);
  }
}
