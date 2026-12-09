import 'dart:async';
import 'dart:io';
import 'package:background_downloader/background_downloader.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'addon.dart';
import 'addon_store.dart';
import 'foreground_service.dart';
import 'models.dart';
import 'scan_queue.dart';
import 'settings_store.dart';
import 'subtitle_pick.dart';
import 'torrent_service.dart';
import 'l10n.dart';

class DownloadRecord {
  final String id;
  final String title;
  final String videoId;
  final String type;
  final String url;
  final String filename;
  final int createdAt;
  final String? poster; // بوستر العنوان (للعرض بشاشة التنزيلات)
  String? subFilename; // الترجمة المحفوظة مع الفيديو (إن لقينا عربي)
  String? subFilename2; // الترجمة الثانية المحفوظة (حسب لغتها المفضلة)
  int status; // TaskStatus.index
  double progress; // 0..1
  int? size; // بايت
  int? fileIdx; // تورنت: رقم الملف المطلوب
  String? saveDir; // تورنت: مجلد الحفظ
  String? localPath; // تورنت: مسار الفيديو بعد الاكتمال

  // حالة لحظية (ما تنحفظ)
  double speed = 0; // بايت/ثانية
  int peers = 0;
  int? etaSec;
  bool waitingWifi = false;
  bool queued = false; // تورنت بانتظار دوره
  String debug = ''; // قيم المحرك الخام (للتشخيص بشاشة التنزيلات)
  String? selPath; // مسار الملف المختار داخل التورنت
  int? selIdx; // رقم الملف المختار داخل التورنت

  DownloadRecord({
    required this.id,
    required this.title,
    required this.videoId,
    required this.type,
    required this.url,
    required this.filename,
    required this.createdAt,
    this.poster,
    this.subFilename,
    this.subFilename2,
    this.status = 0,
    this.progress = 0,
    this.size,
    this.fileIdx,
    this.saveDir,
    this.localPath,
  });

  bool get isTorrent => url.startsWith('magnet:');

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
        'poster': poster,
        'subFilename': subFilename,
        'subFilename2': subFilename2,
        'status': status,
        'progress': progress,
        'size': size,
        'fileIdx': fileIdx,
        'saveDir': saveDir,
        'localPath': localPath,
      };

  factory DownloadRecord.fromJson(Map<String, dynamic> j) => DownloadRecord(
        id: j['id'] as String,
        title: j['title'] as String,
        videoId: j['videoId'] as String,
        type: j['type'] as String,
        url: j['url'] as String,
        filename: j['filename'] as String,
        createdAt: j['createdAt'] as int,
        poster: j['poster'] as String?,
        subFilename: j['subFilename'] as String?,
        subFilename2: j['subFilename2'] as String?,
        status: j['status'] as int,
        progress: (j['progress'] as num).toDouble(),
        size: j['size'] as int?,
        fileIdx: j['fileIdx'] as int?,
        saveDir: j['saveDir'] as String?,
        localPath: j['localPath'] as String?,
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
  final Map<String, int> _tids = {}; // رقم السجل -> رقم التورنت بالمحرك
  final Set<String> _selected = {};
  final Map<String, DateTime> _launchedAt = {};
  Timer? _poll;
  StreamSubscription? _netSub;
  bool _onWifi = true;
  final Map<String, ({DateTime t, double p})> _last = {};
  final Map<String, double> _fracRate = {};

  static const _maxActiveTorrents = 2;
  int _lastStamp = 0;
  final Set<String> _launching = {};
  final Map<String, int> _engineByHash = {}; // تورنتات لسه بالمحرك (حتى بعد الاكتمال)
  final Map<String, String> _dirByHash = {};
  final Map<String, DateTime> _selectedAt = {};
  final Set<String> _watching = {}; // تنزيلات تنشاف الحين (ما نوقف تورنتها وقت الاكتمال)

  /// نقدر نشاهد التنزيل الحين؟ (تورنت شغّال وملفه انختار)
  bool canWatchNow(DownloadRecord r) =>
      r.isTorrent &&
      !r.isComplete &&
      !r.waitingWifi &&
      r.taskStatus == TaskStatus.running &&
      _tids.containsKey(r.id) &&
      _selected.contains(r.id);

  /// يجهز رابط بث محلي لتنزيل لسه ما اكتمل
  Future<({String url, int? streamId})> openStream(
    DownloadRecord r, {
    void Function(String msg)? onStatus,
    bool Function()? isCancelled,
  }) async {
    final tid = _tids[r.id];
    if (tid == null) throw Exception('التنزيل مو شغّال حالياً');
    _watching.add(r.id);
    try {
      return await TorrentDownloader.streamExisting(
        tid,
        r.fileIdx ?? r.selIdx,
        onStatus: onStatus,
        isCancelled: isCancelled,
      );
    } catch (_) {
      _watching.remove(r.id);
      rethrow;
    }
  }

  /// انتهت المشاهدة: نسكّر البث، ولو التنزيل اكتمل أثناءها نوقف التورنت (الرفع)
  void endWatch(DownloadRecord r, int? streamId) {
    TorrentDownloader.stopStream(streamId);
    _watching.remove(r.id);
    if (r.isComplete) {
      final h = _hashOf(r.url);
      final t = _engineByHash[h];
      if (t != null && !_records.values.any((o) => _holdsSlot(o) && _hashOf(o.url) == h)) {
        TorrentDownloader.pause(t);
      }
    }
  }

  int _stamp() {
    final n = DateTime.now().millisecondsSinceEpoch;
    _lastStamp = n > _lastStamp ? n : _lastStamp + 1;
    return _lastStamp;
  }

  void refresh() => notifyListeners();

  bool hasDownload(String videoId) => _records.values.any((r) =>
      r.videoId == videoId &&
      r.taskStatus != TaskStatus.failed &&
      r.taskStatus != TaskStatus.canceled &&
      r.taskStatus != TaskStatus.notFound);

  static String _hashOf(String magnet) {
    final m = RegExp(r'btih:([0-9a-zA-Z]+)').firstMatch(magnet);
    return (m?.group(1) ?? magnet).toLowerCase();
  }

  /// تورنتات تتشارك نفس المجلد (حلقات من حزمة موسم وحدة)
  bool _sharedDir(DownloadRecord r) =>
      r.saveDir != null && _records.values.any((o) => o.id != r.id && o.isTorrent && o.saveDir == r.saveDir);

  bool _holdsSlot(DownloadRecord r) =>
      r.isTorrent &&
      !r.waitingWifi &&
      !r.isComplete &&
      r.taskStatus != TaskStatus.paused &&
      (_tids.containsKey(r.id) || _launching.contains(r.id));

  /// جدولة: بحد أقصى [_maxActiveTorrents] تورنت بنفس الوقت، وحلقات نفس الحزمة وحدة ورا الثانية
  void _pump() {
    final holders = _records.values.where(_holdsSlot).toList();
    var slots = _maxActiveTorrents - holders.length;
    final hashes = {for (final r in holders) _hashOf(r.url)};
    final pending = _records.values
        .where((r) =>
            r.isTorrent &&
            !r.waitingWifi &&
            !_tids.containsKey(r.id) &&
            !_launching.contains(r.id) &&
            (r.taskStatus == TaskStatus.enqueued || r.taskStatus == TaskStatus.running))
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    var changed = false;
    for (final r in pending) {
      final h = _hashOf(r.url);
      if (slots > 0 && !hashes.contains(h)) {
        slots--;
        hashes.add(h);
        r.queued = false;
        unawaited(_launch(r));
      } else if (!r.queued) {
        r.queued = true;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// يفرّغ مقبض التورنت بالمحرك. لو المجلد مشترك مع حلقات ثانية نوقفه بس (حتى ما تنحذف ملفاتها)
  void _releaseEngine(DownloadRecord r, int? tid, {bool keepFiles = false}) {
    final h = _hashOf(r.url);
    if (_sharedDir(r)) {
      if (tid != null) TorrentDownloader.pause(tid);
      return;
    }
    final t = tid ?? _engineByHash[h];
    if (t != null) {
      // stop = disposeTorrent يحذف الملفات؛ عند الفشل نبقيها حتى تكمل المحاولة من نفس التقدم
      keepFiles ? TorrentDownloader.release(t) : TorrentService.stop(t);
    }
    _engineByHash.remove(h);
    _dirByHash.remove(h);
  }

  bool get wifiOnly => SettingsStore.wifiOnly;
  bool get _netAllowed => !wifiOnly || _onWifi;

  Future<void> setWifiOnly(bool v) async {
    await SettingsStore.setWifiOnly(v);
    _applyNetwork();
  }

  static bool _isWifi(dynamic r) {
    final list = r is Iterable ? r.toList() : [r];
    return list.any((e) {
      final s = e.toString().toLowerCase();
      return s.contains('wifi') || s.contains('ethernet');
    });
  }

  /// عند تغيّر الشبكة: نوقف تورنتات التنزيل لو انقطع الواي فاي، ونكمّلها لما يرجع
  void _applyNetwork() {
    if (_netAllowed) {
      for (final r in _records.values.where((r) => r.waitingWifi).toList()) {
        unawaited(resume(r));
      }
    } else {
      for (final r in _records.values.where((r) => r.isTorrent).toList()) {
        final st = r.taskStatus;
        if (r.waitingWifi || (st != TaskStatus.running && st != TaskStatus.enqueued)) continue;
        final tid = _tids[r.id];
        if (tid != null) TorrentDownloader.pause(tid);
        r.waitingWifi = true;
        r.speed = 0;
        r.etaSec = null;
      }
    }
    notifyListeners();
  }

  /// نسبة التنزيل للعرض: ما نطلّع 100% إلا لو التنزيل اكتمل فعلاً.
  /// الـ round() القديم كان يطلّع 100% لما يكون التقدم 99.5%..99.9% والتنزيل لسه شغّال.
  /// فوق 99% نعرض خانة عشرية (99.8%) حتى يبين إنه لسه يتحرك.
  static String fmtPct(double p, {bool complete = false}) {
    if (complete) return '100%';
    final v = (p.isNaN ? 0.0 : p).clamp(0.0, 1.0) * 100;
    if (v >= 99) {
      final capped = v > 99.9 ? 99.9 : v;
      return '${((capped * 10).floor() / 10).toStringAsFixed(1)}%';
    }
    return '${v.floor()}%';
  }

  /// المحمّل من الحجم الكلي بالميغابايت (floor، وما يساوي الكلي إلا عند الاكتمال)
  static String fmtDoneOfTotal(int size, double p, {bool complete = false}) {
    final total = (size / 1048576).round();
    if (complete) return '$total / $total MB';
    var done = (size * p.clamp(0.0, 1.0) / 1048576).floor();
    if (total > 0 && done >= total) done = total - 1;
    if (done < 0) done = 0;
    return '$done / $total MB';
  }

  static String fmtSpeed(double bps) {
    if (bps >= 1048576) return '${(bps / 1048576).toStringAsFixed(1)} MB/s';
    return '${(bps / 1024).round()} KB/s';
  }

  static String fmtEta(int s) {
    if (s < 60) return '$s ث';
    if (s < 3600) return '${(s / 60).ceil()} د';
    return '${s ~/ 3600} س ${(s % 3600) ~/ 60} د';
  }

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

    // تقدم 100% محفوظ لتورنت ما اكتمل = قراءة غلط من النسخة القديمة (كانت تثبت الرقم على 100%)؛ المحرك يعيد حسابه بعد فحص الملفات
    for (final r in _records.values.where((r) => r.isTorrent && !r.isComplete && r.progress >= 0.999)) {
      r.progress = 0;
      _persist(r);
    }

    final d = FileDownloader();
    d.configureNotificationForGroup(
      _group,
      running: TaskNotification(tr('جاري التنزيل'), '{displayName}'),
      complete: TaskNotification(tr('اكتمل التنزيل'), '{displayName}'),
      error: TaskNotification(tr('فشل التنزيل'), '{displayName}'),
      paused: TaskNotification(tr('التنزيل متوقف'), '{displayName}'),
      progressBar: true,
    );
    d.updates.listen(_onUpdate);
    await d.trackTasks();
    await d.resumeFromBackground(); // يستلم تحديثات صارت والتطبيق مسكّر

    try {
      _onWifi = _isWifi(await Connectivity().checkConnectivity());
      _netSub = Connectivity().onConnectivityChanged.listen((r) {
        _onWifi = _isWifi(r);
        _applyNetwork();
      });
    } catch (_) {}

    // تورنتات كانت شغالة قبل ما يتسكر التطبيق: نكمّلها (بدون انتظار حتى ما يتأخر فتح التطبيق)
    for (final r in _records.values.where((r) => r.isTorrent && !r.isComplete)) {
      final st = r.taskStatus;
      if (st == TaskStatus.running || st == TaskStatus.enqueued) {
        if (!_netAllowed) r.waitingWifi = true;
      }
    }
    _pump();
  }

  void _onUpdate(TaskUpdate u) {
    final r = _records[u.task.taskId];
    if (r == null) return;
    if (u is TaskStatusUpdate) {
      r.status = u.status.index;
      if (u.status == TaskStatus.complete) {
        r.progress = 1;
        _scheduleScan(r);
      }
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
    String? poster,
  }) async {
    await _askNotificationPermission();
    final stamp = _stamp();
    final id = stamp.toString();
    final filename = 'dl_$id.${_ext(url)}';
    final r = DownloadRecord(
      id: id,
      title: title,
      videoId: videoId,
      type: type,
      url: url,
      filename: filename,
      createdAt: stamp,
      poster: poster,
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
      requiresWiFi: wifiOnly,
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

  // ───────────── تنزيل التورنت ─────────────

  Future<void> startTorrent({
    required String magnet,
    int? fileIdx,
    required String title,
    required String videoId,
    required String type,
    String? poster,
  }) async {
    final stamp = _stamp();
    final id = stamp.toString();
    final base = File(await _pathTask('x').filePath()).parent.path;
    final r = DownloadRecord(
      id: id,
      title: title,
      videoId: videoId,
      type: type,
      url: magnet,
      filename: '',
      createdAt: stamp,
      poster: poster,
      fileIdx: fileIdx,
      saveDir: '$base/t_$id',
      status: TaskStatus.enqueued.index,
    );
    _records[id] = r;
    _persist(r);
    await _askNotificationPermission();
    if (_netAllowed) {
      notifyListeners();
      _pump();
    } else {
      r.waitingWifi = true; // يبدأ تلقائياً لما يتصل بالواي فاي
      notifyListeners();
    }
    _saveSubtitle(r);
  }

  Future<void> _launch(DownloadRecord r) async {
    _launching.add(r.id);
    try {
      final h = _hashOf(r.url);
      final existing = _engineByHash[h];
      int tid;
      if (existing != null) {
        // نفس الحزمة (مثلاً حلقة ثانية من نفس الموسم): نعيد استخدام التورنت بدل ما نضيفه مرتين
        tid = existing;
        r.saveDir = _dirByHash[h] ?? r.saveDir;
        TorrentDownloader.resume(tid);
      } else {
        final (id, dir) = await TorrentDownloader.add(r.url, r.saveDir!);
        tid = id;
        r.saveDir = dir;
        _engineByHash[h] = tid;
        _dirByHash[h] = dir;
      }
      _tids[r.id] = tid;
      if (r.progress >= 0.999) r.progress = 0; // لا نبدأ من 100% وهمي
      _selected.remove(r.id);
      _selectedAt.remove(r.id);
      _launchedAt[r.id] = DateTime.now();
      r.queued = false;
      r.status = TaskStatus.enqueued.index;
      _persist(r);
      _startPolling();
    } catch (_) {
      r.status = TaskStatus.failed.index;
      _persist(r);
    } finally {
      _launching.remove(r.id);
    }
    notifyListeners();
  }

  void _startPolling() {
    _poll ??= Timer.periodic(const Duration(seconds: 2), (_) => _tick());
  }

  void _fail(DownloadRecord r) {
    final tid = _tids.remove(r.id);
    _releaseEngine(r, tid, keepFiles: true);
    r.status = TaskStatus.failed.index;
    _persist(r);
    _pump();
  }

  int _lastSave = 0;
  // مرات قراءة "100%" المشكوك فيها (بدون مصادر وبدون سرعة وبعد تقدم منخفض)
  final Map<String, int> _suspect = {};

  void _tick() {
    var changed = false;
    var n = 0; // تورنتات شغالة
    var measured = 0;
    var sumP = 0.0;
    var sumSpeed = 0.0;
    final now = DateTime.now();
    for (final r in _records.values.where((r) => r.isTorrent).toList()) {
      final tid = _tids[r.id];
      if (tid == null || r.waitingWifi || r.taskStatus == TaskStatus.paused) continue;
      n++;
      final s = TorrentDownloader.snap(tid);
      if (s == null) continue;
      r.debug = '${s.debug} sel=${_selected.contains(r.id)}';
      if (r.peers != s.peers) {
        r.peers = s.peers;
        changed = true;
      }
      if (!s.hasMetadata) {
        final t = _launchedAt[r.id];
        // لو التنزيل عنده تقدم محفوظ (إعادة فتح) ما نفشّله: نبقى ننتظر المصادر بدل ما نخسر الاستمرار
        if (t != null && r.progress <= 0 && now.difference(t) > const Duration(minutes: 5)) {
          _fail(r); // ما لكينا مصادر
          n--;
          changed = true;
        }
        continue;
      }
      if (!_selected.contains(r.id)) {
        ({int? size, String? path, int? idx})? sel;
        try {
          sel = TorrentDownloader.selectFile(tid, r.fileIdx);
        } catch (_) {}
        final size = sel?.size;
        if (size != null && size > 0) r.size = size;
        r.selPath = sel?.path;
        r.selIdx = sel?.idx;
        TorrentDownloader.setSequential(tid, SettingsStore.sequentialDownload);
        _selectedAt[r.id] = now;
        _selected.add(r.id);
        r.status = TaskStatus.running.index;
        _persist(r);
        changed = true;
      }

      // السرعة والوقت المتبقي (المعدل يُنعَّم حتى ما يقفز الرقم)
      final prev = _last[r.id];
      if (prev != null) {
        final dt = now.difference(prev.t).inMilliseconds / 1000;
        if (dt > 0) {
          final inst = (s.progress - prev.p) / dt;
          final old = _fracRate[r.id];
          _fracRate[r.id] = old == null ? inst : old * 0.8 + inst * 0.2;
        }
      }
      _last[r.id] = (t: now, p: s.progress);
      final fr = _fracRate[r.id] ?? 0.0;
      final bps = s.rate ?? ((r.size != null && r.size! > 0) ? fr * r.size! : 0.0);
      r.speed = bps < 0 ? 0 : bps;
      r.etaSec = fr > 0 ? ((1 - s.progress) / fr).round() : null;
      // بعد تبديل الملف داخل نفس التورنت (حزمة موسم) قد تبقى قراءة "مكتمل" قديمة لثواني
      final settled = now.difference(_selectedAt[r.id] ?? now).inSeconds >= 5;
      var stale = !settled && s.progress >= 0.999;
      // قفزة مفاجئة إلى 100% بدون أي مصدر ولا سرعة وبعد تقدم منخفض = قراءة وهمية من المحرك
      // (مثلاً لما كل ملفات التورنت أولويتها صفر فيحسبها المحرك "مكتمل"). ما نصدّقها ولا نكمّل التنزيل بيها.
      // بعد ~30 ثانية (15 قراءة) نصدّق المحرك: يمكن التورنت كان مكتمل فعلاً من جلسة سابقة
      final c0 = _suspect[r.id] ?? 0;
      final bogus100 = s.progress >= 0.999 && s.peers == 0 && (s.rate ?? 0) <= 0 && r.progress < 0.9 && c0 < 15;
      if (bogus100) {
        stale = true;
        final c = c0 + 1;
        _suspect[r.id] = c;
        // بعد ~10 ثواني نعيد اختيار الملف (يعيد ضبط الأولويات) مرة وحدة
        if (c == 5) {
          _selected.remove(r.id);
        }
      } else {
        _suspect.remove(r.id);
      }
      // بعد إعادة التشغيل المحرك يفحص الملفات الموجودة أولاً ويعطي 0% مؤقتاً: نبقي التقدم المحفوظ ولا ننزل عنه
      final restoring = now.difference(_launchedAt[r.id] ?? now) < const Duration(minutes: 3) &&
          r.progress < 0.99 &&
          s.progress + 0.02 < r.progress;
      if (!stale && !restoring) r.progress = s.progress;
      changed = true;

      measured++;
      sumP += r.progress;
      sumSpeed += r.speed;
      if (s.finished && !stale) _completeTorrent(r, tid);
    }
    if (changed) notifyListeners();

    // نحفظ التقدم كل 10 ثواني (قبل كان ما ينحفظ، فيرجع 0% بعد إغلاق التطبيق)
    final nowMs = now.millisecondsSinceEpoch;
    if (n > 0 && nowMs - _lastSave > 10000) {
      _lastSave = nowMs;
      for (final r in _records.values) {
        if (r.isTorrent && _tids.containsKey(r.id) && !r.isComplete) _persist(r);
      }
    }

    if (n > 0) {
      final text = measured == 0
          ? 'جاري جلب معلومات التورنت...'
          : 'تنزيل ${n > 1 ? '$n ملفات • ' : ''}${fmtPct(sumP / measured)}'
              '${sumSpeed > 0 ? ' • ${fmtSpeed(sumSpeed)}' : ''}';
      DownloadForeground.update(text);
    } else {
      DownloadForeground.stop();
      _poll?.cancel();
      _poll = null;
    }
    _pump();
  }

  Future<void> _completeTorrent(DownloadRecord r, int tid) async {
    _tids.remove(r.id); // حتى ما ينعاد الاكتمال بالدورة الجاية
    _selected.remove(r.id);
    _selectedAt.remove(r.id);
    if (!_watching.contains(r.id)) TorrentDownloader.pause(tid); // نوقف الرفع (seeding)
    final f = await _findVideo(r);
    if (f == null) {
      r.status = TaskStatus.failed.index;
      r.progress = 0; // ما لكينا الملف: ما نخلي 100% يبقى محفوظ
    } else {
      r.localPath = f.path;
      r.size = await f.length();
      r.progress = 1;
      r.speed = 0;
      r.etaSec = null;
      r.status = TaskStatus.complete.index;
      _scheduleScan(r);
    }
    _persist(r);
    notifyListeners();
    _pump();
  }

  /// بعد اكتمال التنزيل: نضيف الفيلم لطابور فحص المشاهد (إذا مفعّل)
  void _scheduleScan(DownloadRecord r) {
    videoPath(r).then((p) => ScanQueue.enqueue(r.videoId, p)).catchError((_) {});
  }

  /// ملف الفيديو الخاص بهالتنزيل: المسار المختار لو عرفناه، وإلا نبحث بالمجلد
  Future<File?> _findVideo(DownloadRecord r) async {
    final dir = r.saveDir!;
    final sp = r.selPath;
    if (sp != null && sp.isNotEmpty) {
      final f = File(sp.startsWith('/') ? sp : '$dir/$sp');
      if (await f.exists()) return f;
    }
    final shared = _sharedDir(r);
    final claimed = {
      for (final o in _records.values)
        if (o.id != r.id && o.localPath != null) o.localPath!
    };
    final re = RegExp(r'\.(mp4|mkv|avi|mov|webm|m4v|ts)$', caseSensitive: false);
    File? best;
    var bestKey = -1;
    try {
      await for (final e in Directory(dir).list(recursive: true)) {
        if (e is! File || !re.hasMatch(e.path) || claimed.contains(e.path)) continue;
        // مجلد مشترك: الأحدث تعديلاً (آخر ملف اكتمل)، وإلا الأكبر حجماً
        final key = shared ? (await e.lastModified()).millisecondsSinceEpoch : await e.length();
        if (key > bestKey) {
          best = e;
          bestKey = key;
        }
      }
    } catch (_) {}
    return best;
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

  /// نحفظ أول ترجمة عربية، والترجمة الثانية (حسب لغتها المفضلة) جنب الفيديو حتى تشتغل بدون إنترنت
  Future<void> _saveSubtitle(DownloadRecord r) async {
    try {
      final all = await _fetchSubs(r.type, r.videoId);
      final ar = all.where((s) => s.isArabic).toList();
      if (ar.isNotEmpty) {
        final name = 'dl_${r.id}.ar.srt';
        if (await _downloadSub(ar.first.url, name) && _records.containsKey(r.id)) {
          r.subFilename = name;
          _persist(r);
          notifyListeners();
        }
      }
      final lang2 = SettingsStore.subtitleLang2;
      if (lang2 != 'off' && lang2 != 'ara') {
        final c2 = SubtitlePick.forLang(all, lang2);
        if (c2.isNotEmpty) {
          final name = 'dl_${r.id}.2.srt';
          if (await _downloadSub(c2.first.url, name) && _records.containsKey(r.id)) {
            r.subFilename2 = name;
            _persist(r);
            notifyListeners();
          }
        }
      }
    } catch (_) {}
  }

  Future<bool> _downloadSub(String url, String name) async {
    try {
      final t = DownloadTask(
        url: url,
        filename: name,
        directory: _dir,
        baseDirectory: BaseDirectory.applicationDocuments,
        updates: Updates.none,
        retries: 2,
      );
      final res = await FileDownloader().download(t);
      return res.status == TaskStatus.complete;
    } catch (_) {
      return false;
    }
  }

  Future<String> videoPath(DownloadRecord r) async =>
      r.localPath ?? await _pathTask(r.filename).filePath();

  Future<String?> subtitlePath(DownloadRecord r) async {
    if (r.subFilename == null) return null;
    final p = await _pathTask(r.subFilename!).filePath();
    return await File(p).exists() ? p : null;
  }

  Future<String?> subtitlePath2(DownloadRecord r) async {
    if (r.subFilename2 == null) return null;
    final p = await _pathTask(r.subFilename2!).filePath();
    return await File(p).exists() ? p : null;
  }

  Future<void> pause(DownloadRecord r) async {
    if (r.isTorrent) {
      final tid = _tids[r.id];
      if (tid != null) TorrentDownloader.pause(tid);
      r.waitingWifi = false;
      r.queued = false;
      r.speed = 0;
      r.etaSec = null;
      r.status = TaskStatus.paused.index;
      _persist(r);
      notifyListeners();
      _pump();
      return;
    }
    final t = await FileDownloader().taskForId(r.id);
    if (t is DownloadTask) await FileDownloader().pause(t);
  }

  Future<void> resume(DownloadRecord r) async {
    if (r.isTorrent) {
      r.waitingWifi = false;
      _last.remove(r.id);
      _fracRate.remove(r.id);
      final tid = _tids[r.id];
      if (tid != null) {
        TorrentDownloader.resume(tid);
        r.status = (_selected.contains(r.id) ? TaskStatus.running : TaskStatus.enqueued).index;
        _persist(r);
        notifyListeners();
        _startPolling();
      } else {
        // بعد إعادة فتح التطبيق أو كان بالدور: ندخله بالجدولة
        r.status = TaskStatus.enqueued.index;
        _persist(r);
        notifyListeners();
        _pump();
      }
      return;
    }
    final t = await FileDownloader().taskForId(r.id);
    if (t is DownloadTask) await FileDownloader().resume(t);
  }

  Future<void> remove(DownloadRecord r) async {
    try {
      if (r.isTorrent) {
        final tid = _tids.remove(r.id);
        final shared = _sharedDir(r);
        _releaseEngine(r, tid);
        _selected.remove(r.id);
        _selectedAt.remove(r.id);
        _watching.remove(r.id);
        _launchedAt.remove(r.id);
        _last.remove(r.id);
        _fracRate.remove(r.id);
        if (r.saveDir != null && !shared) {
          final d = Directory(r.saveDir!);
          if (await d.exists()) await d.delete(recursive: true);
        }
      }
    } catch (_) {}
    try {
      await FileDownloader().cancelTaskWithId(r.id);
    } catch (_) {}
    // ملاحظة: التورنت الجاري ما عنده filename بعد، فلازم ما نبني مساره (كان هذا سبب إن الحذف يفشل)
    final paths = <String>[];
    try {
      if (r.localPath != null) {
        paths.add(r.localPath!);
      } else if (r.filename.isNotEmpty) {
        paths.add(await _pathTask(r.filename).filePath());
      }
      if (r.subFilename != null) paths.add(await _pathTask(r.subFilename!).filePath());
      if (r.subFilename2 != null) paths.add(await _pathTask(r.subFilename2!).filePath());
    } catch (_) {}
    for (final p in paths) {
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    // السجل يتشال دايماً حتى لو شي من اللي فوق فشل
    _records.remove(r.id);
    try {
      await _box.delete(r.id);
    } catch (_) {}
    notifyListeners();
    _pump();
  }

  Future<void> retry(DownloadRecord r) async {
    // تورنت فاشل وعنده ملفات: نكمّل من نفس المكان بدل ما نحذف كل شي ونبدأ من الصفر
    if (r.isTorrent && r.saveDir != null && !r.isComplete) {
      r.status = TaskStatus.enqueued.index;
      r.queued = false;
      r.waitingWifi = !_netAllowed;
      _persist(r);
      notifyListeners();
      _pump();
      return;
    }
    // تنزيل مباشر فاشل (مثلاً انقطع النت): نحاول نكمّل من الجزء المحمّل بدل ما نمسحه ونبدي من الصفر
    if (!r.isTorrent && !r.isComplete) {
      try {
        final t = await FileDownloader().taskForId(r.id);
        if (t is DownloadTask) {
          final oldProgress = r.progress; // نحفظ التقدم حتى ما يرجع 0% بالشاشة
          if (await FileDownloader().resume(t)) {
            r.status = TaskStatus.enqueued.index;
            r.progress = oldProgress;
            _persist(r);
            notifyListeners();
            return;
          }
          // ما نقدر نكمّل (السيرفر ما يدعم، أو الملف المؤقت انحذف): نعيد جدولة نفس المهمة
          if (await FileDownloader().enqueue(t)) {
            r.status = TaskStatus.enqueued.index;
            _persist(r);
            notifyListeners();
            return;
          }
        }
      } catch (_) {}
    }
    final url = r.url, title = r.title, videoId = r.videoId, type = r.type;
    final idx = r.fileIdx;
    await remove(r);
    if (url.startsWith('magnet:')) {
      await startTorrent(magnet: url, fileIdx: idx, title: title, videoId: videoId, type: type);
    } else {
      await start(url: url, title: title, videoId: videoId, type: type);
    }
  }
}
