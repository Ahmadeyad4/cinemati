import 'dart:io';
import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'addon.dart';
import 'addon_store.dart';
import 'models.dart';

class DownloadRecord {
  final String id;
  final String title;
  final String videoId;
  final String type;
  final String url;
  final String filename;
  final int createdAt;
  String? subFilename; // الترجمة المحفوظة مع الفيديو (إن لقينا عربي)
  int status; // TaskStatus.index
  double progress; // 0..1
  int? size; // بايت

  DownloadRecord({
    required this.id,
    required this.title,
    required this.videoId,
    required this.type,
    required this.url,
    required this.filename,
    required this.createdAt,
    this.subFilename,
    this.status = 0,
    this.progress = 0,
    this.size,
  });

  TaskStatus get taskStatus => TaskStatus.values[status.clamp(0, TaskStatus.values.length - 1)];
  bool get isComplete => taskStatus == TaskStatus.complete;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'videoId': videoId,
        'type': type,
        'url': url,
        'filename': filename,
        'createdAt': createdAt,
        'subFilename': subFilename,
        'status': status,
        'progress': progress,
        'size': size,
      };

  factory DownloadRecord.fromJson(Map<String, dynamic> j) => DownloadRecord(
        id: j['id'] as String,
        title: j['title'] as String,
        videoId: j['videoId'] as String,
        type: j['type'] as String,
        url: j['url'] as String,
        filename: j['filename'] as String,
        createdAt: j['createdAt'] as int,
        subFilename: j['subFilename'] as String?,
        status: j['status'] as int,
        progress: (j['progress'] as num).toDouble(),
        size: j['size'] as int?,
      );
}

/// يدير تنزيل الفيديوهات بالخلفية (background_downloader) ويحفظ السجل بـ Hive
class DownloadManager extends ChangeNotifier {
  static final DownloadManager instance = DownloadManager._();
  DownloadManager._();

  static const _group = 'videos';
  static const _dir = 'downloads';

  late Box _box;
  final Map<String, DownloadRecord> _records = {};
  bool _askedNotif = false;

  List<DownloadRecord> get all {
    final l = _records.values.toList();
    l.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return l;
  }

  /// روابط HLS/DASH مقسّمة لقطع، ما تنزّل كملف واحد
  static bool canDownload(String url) {
    final u = url.toLowerCase();
    return !u.contains('.m3u8') && !u.contains('.mpd');
  }

  Future<void> init() async {
    _box = await Hive.openBox('downloads');
    for (final k in _box.keys) {
      final j = Map<String, dynamic>.from(_box.get(k) as Map);
      _records[k as String] = DownloadRecord.fromJson(j);
    }

    final d = FileDownloader();
    d.configureNotificationForGroup(
      _group,
      running: const TaskNotification('جاري التنزيل', '{displayName}'),
      complete: const TaskNotification('اكتمل التنزيل', '{displayName}'),
      error: const TaskNotification('فشل التنزيل', '{displayName}'),
      paused: const TaskNotification('التنزيل متوقف', '{displayName}'),
      progressBar: true,
    );
    d.updates.listen(_onUpdate);
    await d.trackTasks();
    await d.resumeFromBackground(); // يستلم تحديثات صارت والتطبيق مسكّر
  }

  void _onUpdate(TaskUpdate u) {
    final r = _records[u.task.taskId];
    if (r == null) return;
    if (u is TaskStatusUpdate) {
      r.status = u.status.index;
      if (u.status == TaskStatus.complete) r.progress = 1;
      _persist(r);
    } else if (u is TaskProgressUpdate) {
      if (u.progress >= 0) r.progress = u.progress;
      if (u.hasExpectedFileSize) r.size = u.expectedFileSize;
    }
    notifyListeners();
  }

  void _persist(DownloadRecord r) => _box.put(r.id, r.toJson());

  DownloadTask _pathTask(String filename) => DownloadTask(
        url: 'http://localhost',
        filename: filename,
        directory: _dir,
        baseDirectory: BaseDirectory.applicationDocuments,
      );

  String _ext(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    final m = RegExp(r'\.(mp4|mkv|avi|mov|webm|m4v|ts)$').firstMatch(path);
    return m?.group(1) ?? 'mp4';
  }

  Future<void> _askNotificationPermission() async {
    if (_askedNotif) return;
    _askedNotif = true;
    try {
      final p = FileDownloader().permissions;
      if (await p.status(PermissionType.notifications) != PermissionStatus.granted) {
        await p.request(PermissionType.notifications);
      }
    } catch (_) {}
  }

  Future<void> start({
    required String url,
    required String title,
    required String videoId,
    required String type,
  }) async {
    await _askNotificationPermission();
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final filename = 'dl_$id.${_ext(url)}';
    final r = DownloadRecord(
      id: id,
      title: title,
      videoId: videoId,
      type: type,
      url: url,
      filename: filename,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    _records[id] = r;
    _persist(r);
    notifyListeners();

    final task = DownloadTask(
      taskId: id,
      url: url,
      filename: filename,
      directory: _dir,
      baseDirectory: BaseDirectory.applicationDocuments,
      group: _group,
      updates: Updates.statusAndProgress,
      allowPause: true,
      retries: 3,
      displayName: title,
    );
    final ok = await FileDownloader().enqueue(task);
    if (!ok) {
      r.status = TaskStatus.failed.index;
      _persist(r);
      notifyListeners();
      return;
    }
    _saveSubtitle(r); // بالتوازي، بدون انتظار
  }

  Future<List<SubtitleItem>> _fetchSubs(String type, String videoId) async {
    final manifests = <AddonManifest>[];
    await Future.wait(AddonStore.urls.map((u) async {
      try {
        manifests.add(await AddonClient.fetchManifest(u));
      } catch (_) {}
    }));
    final all = <SubtitleItem>[];
    await Future.wait(manifests.where((m) => m.hasSubtitles).map((m) async {
      try {
        all.addAll(await AddonClient.subtitles(m, type, videoId));
      } catch (_) {}
    }));
    return all;
  }

  /// نحفظ أول ترجمة عربية لقيناها جنب الفيديو حتى تشتغل بدون إنترنت
  Future<void> _saveSubtitle(DownloadRecord r) async {
    try {
      final ar = (await _fetchSubs(r.type, r.videoId)).where((s) => s.isArabic).toList();
      if (ar.isEmpty) return;
      final name = 'dl_${r.id}.ar.srt';
      final t = DownloadTask(
        url: ar.first.url,
        filename: name,
        directory: _dir,
        baseDirectory: BaseDirectory.applicationDocuments,
        updates: Updates.none,
        retries: 2,
      );
      final res = await FileDownloader().download(t);
      if (res.status == TaskStatus.complete && _records.containsKey(r.id)) {
        r.subFilename = name;
        _persist(r);
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<String> videoPath(DownloadRecord r) => _pathTask(r.filename).filePath();

  Future<String?> subtitlePath(DownloadRecord r) async {
    if (r.subFilename == null) return null;
    final p = await _pathTask(r.subFilename!).filePath();
    return await File(p).exists() ? p : null;
  }

  Future<void> pause(DownloadRecord r) async {
    final t = await FileDownloader().taskForId(r.id);
    if (t is DownloadTask) await FileDownloader().pause(t);
  }

  Future<void> resume(DownloadRecord r) async {
    final t = await FileDownloader().taskForId(r.id);
    if (t is DownloadTask) await FileDownloader().resume(t);
  }

  Future<void> remove(DownloadRecord r) async {
    try {
      await FileDownloader().cancelTaskWithId(r.id);
    } catch (_) {}
    final paths = <String>[await videoPath(r)];
    if (r.subFilename != null) paths.add(await _pathTask(r.subFilename!).filePath());
    for (final p in paths) {
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    _records.remove(r.id);
    await _box.delete(r.id);
    notifyListeners();
  }

  Future<void> retry(DownloadRecord r) async {
    final url = r.url, title = r.title, videoId = r.videoId, type = r.type;
    await remove(r);
    await start(url: url, title: title, videoId: videoId, type: type);
  }
}
