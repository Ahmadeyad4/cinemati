import 'dart:io';
import 'package:media_store_plus/media_store_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'download_manager.dart';
import 'settings_store.dart';

/// يصدّر فيلم مكتمل من مساحة التطبيق الخاصة إلى مجلد عام بالهاتف:
/// Download/Cinemati/<اسم الفيلم>.mp4 + <اسم الفيلم>.ar.srt (+ ترجمة ثانية) بنفس الاسم وبنفس المكان
class ExportService {
  static const folder = 'Cinemati';
  static bool _inited = false;

  static String _safeName(String s) {
    final t = s
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return t.isEmpty ? 'video' : (t.length > 120 ? t.substring(0, 120).trim() : t);
  }

  static Future<void> _init() async {
    if (_inited) return;
    await MediaStore.ensureInitialized();
    MediaStore.appFolder = folder;
    _inited = true;
  }

  /// ينسخ الملف باسم جديد لمجلد مؤقت (المكتبة تأخذ اسم الملف من المسار) ثم تحفظه بالمجلد العام
  static Future<void> _save(String src, String name, Directory tmp) async {
    final f = await File(src).copy('${tmp.path}/$name');
    await MediaStore().saveFile(
      tempFilePath: f.path,
      dirType: DirType.download,
      dirName: DirName.download,
    );
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// يرجع المسار الظاهر للمستخدم (للرسالة). يرمي استثناء لو فشل.
  static Future<String> export(DownloadRecord r) async {
    if (!Platform.isAndroid) throw Exception('الميزة لأندرويد فقط');
    await _init();
    final video = await DownloadManager.instance.videoPath(r);
    if (!await File(video).exists()) throw Exception('ملف الفيديو غير موجود');

    final base = _safeName(r.title);
    final m = RegExp(r'\.([A-Za-z0-9]{2,4})$').firstMatch(video);
    final ext = (m?.group(1) ?? 'mp4').toLowerCase();

    final tmp = Directory('${(await getTemporaryDirectory()).path}/export');
    await tmp.create(recursive: true);
    try {
      await _save(video, '$base.$ext', tmp);

      final sub1 = await DownloadManager.instance.subtitlePath(r);
      if (sub1 != null) await _save(sub1, '$base.ar.srt', tmp);

      final sub2 = await DownloadManager.instance.subtitlePath2(r);
      if (sub2 != null) {
        final lang = SettingsStore.subtitleLang2;
        await _save(sub2, '$base.${lang == 'off' ? '2' : lang}.srt', tmp);
      }
    } finally {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }
    return 'Download/$folder';
  }
}
