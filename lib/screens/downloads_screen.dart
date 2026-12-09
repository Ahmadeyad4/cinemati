import 'package:background_downloader/background_downloader.dart' show TaskStatus;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/download_manager.dart';
import '../core/export_service.dart';
import '../core/scan_queue.dart';
import '../core/settings_store.dart';
import '../core/skip_store.dart';
import '../core/update_manager.dart';
import '../widgets/torrent_settings.dart';
import 'player_screen.dart';

const _card = Color(0xFF14141B);

/// عنصر عرض: فيلم واحد، أو كل حلقات مسلسل واحد مجمّعة
class _Group {
  final String key;
  final String title;
  final bool isSeries;
  String? poster;
  final List<DownloadRecord> items = [];
  _Group(this.key, this.title, this.isSeries, this.poster);
}

const _showDebug = true;

class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  String _torrentLine(DownloadRecord r) {
    final parts = <String>['جاري التنزيل ${DownloadManager.fmtPct(r.progress)}'];
    if (r.speed > 0) parts.add(DownloadManager.fmtSpeed(r.speed));
    if (r.etaSec != null) parts.add('باقي ${DownloadManager.fmtEta(r.etaSec!)}');
    final size = r.size;
    if (size != null && size > 0) {
      parts.add(DownloadManager.fmtDoneOfTotal(size, r.progress));
    }
    parts.add('${r.peers} مصدر');
    // قريب يخلص بس ما في مصادر: نوضح السبب بدل ما يبين وكأنه عالق على 100%
    if (r.progress >= 0.99 && r.peers == 0 && r.speed <= 0) parts.add('بانتظار آخر القطع');
    return parts.join(' • ');
  }

  String _statusText(DownloadRecord r) {
    if (r.waitingWifi && !r.isComplete) return 'بانتظار الواي فاي';
    if (r.queued && r.isTorrent && r.taskStatus == TaskStatus.enqueued) return 'بانتظار الدور';
    switch (r.taskStatus) {
      case TaskStatus.enqueued:
        return r.isTorrent ? 'جاري جلب معلومات التورنت... (${r.peers} مصدر)' : 'بالانتظار';
      case TaskStatus.running:
        if (r.isTorrent) return _torrentLine(r);
        return 'جاري التنزيل ${DownloadManager.fmtPct(r.progress)}';
      case TaskStatus.complete:
        final mb = r.size != null && r.size! > 0 ? ' • ${(r.size! / 1048576).round()} MB' : '';
        return 'مكتمل$mb${r.subFilename != null ? (r.subFilename2 != null ? ' • مع ترجمتين' : ' • مع ترجمة') : ''}';
      case TaskStatus.paused:
        return 'متوقف ${DownloadManager.fmtPct(r.progress)}';
      case TaskStatus.waitingToRetry:
        return 'إعادة المحاولة...';
      case TaskStatus.notFound:
        return 'الرابط غير موجود';
      case TaskStatus.canceled:
        return 'ملغي';
      case TaskStatus.failed:
        return 'فشل التنزيل';
    }
  }

  Future<void> _play(BuildContext context, DownloadRecord r) async {
    final dm = DownloadManager.instance;
    final path = await dm.videoPath(r);
    final sub = await dm.subtitlePath(r);
    final sub2 = await dm.subtitlePath2(r);
    if (!context.mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          url: path,
          title: r.title,
          videoId: r.videoId,
          type: r.type,
          poster: r.poster,
          subtitlePath: sub,
          subtitlePath2: sub2,
        ),
      ),
    );
  }

  /// مشاهدة تنزيل تورنت لسه ما اكتمل عبر بث محلي، والتنزيل يكمل بالخلفية
  Future<void> _watch(BuildContext context, DownloadRecord r) async {
    final dm = DownloadManager.instance;
    final status = ValueNotifier<String>('جاري تجهيز المشاهدة...');
    var cancelled = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 16),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: status,
                builder: (_, v, __) => Text(v),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              Navigator.pop(context);
            },
            child: const Text('إلغاء'),
          ),
        ],
      ),
    );

    ({String url, int? streamId})? sess;
    Object? err;
    try {
      sess = await dm.openStream(r, onStatus: (m) => status.value = m, isCancelled: () => cancelled);
    } catch (e) {
      err = e;
    }
    if (cancelled || !context.mounted) {
      if (sess != null) dm.endWatch(r, sess.streamId);
      return;
    }
    Navigator.pop(context); // يسكّر الحوار
    if (sess == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت المشاهدة: $err')));
      return;
    }
    final sub = await dm.subtitlePath(r);
    final sub2 = await dm.subtitlePath2(r);
    if (!context.mounted) {
      dm.endWatch(r, sess.streamId);
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          url: sess!.url,
          title: r.title,
          videoId: r.videoId,
          type: r.type,
          poster: r.poster,
          subtitlePath: sub,
          subtitlePath2: sub2,
        ),
      ),
    );
    dm.endWatch(r, sess.streamId);
  }

  /// نسخ الفيلم والترجمة لمجلد عام بالهاتف (Download/Cinemati) بنفس الاسم
  Future<void> _export(BuildContext context, DownloadRecord r) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(
      content: Text('جاري الحفظ في الهاتف... قد ياخذ وقت للأفلام الكبيرة'),
      duration: Duration(minutes: 10),
    ));
    String msg;
    try {
      final where = await ExportService.export(r);
      msg = 'انحفظ بمجلد $where مع الترجمة';
    } catch (e) {
      msg = 'تعذّر الحفظ: $e';
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(msg)));
  }

  // ---------- كارت تحديث التطبيق ----------

  String _updateLine(UpdateManager um) {
    final size = um.info?.size;
    final p = um.progress;
    switch (um.state) {
      case UpdateState.downloading:
        final parts = <String>[p == null ? 'جاري تنزيل التحديث' : 'جاري تنزيل التحديث ${DownloadManager.fmtPct(p)}'];
        if (size != null && size > 0 && p != null) parts.add(DownloadManager.fmtDoneOfTotal(size, p));
        if (um.status.contains('ضعيف')) parts.add(um.status);
        return parts.join(' • ');
      case UpdateState.paused:
        return 'متوقف${p != null ? ' ${DownloadManager.fmtPct(p)}' : ''}';
      case UpdateState.ready:
        return 'اكتمل التنزيل • اضغط للتثبيت';
      case UpdateState.failed:
        return um.status;
      case UpdateState.idle:
        return '';
    }
  }

  Future<void> _installUpdate(BuildContext context) async {
    final err = await UpdateManager.instance.install();
    if (err != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  Future<void> _confirmCancelUpdate(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('إلغاء تحديث التطبيق؟'),
        content: const Text('راح يتحذف الجزء المنزّل من التحديث'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('إلغاء التحديث')),
        ],
      ),
    );
    if (ok == true) UpdateManager.instance.cancel();
  }

  Widget _updateCard(BuildContext context) {
    final um = UpdateManager.instance;
    final info = um.info;
    if (!um.active || info == null) return const SizedBox.shrink();
    final ready = um.state == UpdateState.ready;
    final inProgress = um.state == UpdateState.downloading || um.state == UpdateState.paused;
    final cs = Theme.of(context).colorScheme;

    Widget action;
    if (ready) {
      action = FilledButton(onPressed: () => _installUpdate(context), child: const Text('تثبيت'));
    } else if (um.state == UpdateState.downloading) {
      action = IconButton(tooltip: tr('إيقاف مؤقت'), icon: const Icon(Icons.pause_circle_outline, size: 28), onPressed: um.pause);
    } else if (um.state == UpdateState.paused) {
      action = IconButton(tooltip: tr('استئناف'), icon: const Icon(Icons.play_circle_outline, size: 28), onPressed: um.resume);
    } else {
      action = IconButton(tooltip: tr('إعادة المحاولة'), icon: const Icon(Icons.refresh), onPressed: um.resume);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Material(
        color: _card,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: ready ? () => _installUpdate(context) : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(color: cs.primary.withOpacity(0.18), borderRadius: BorderRadius.circular(8)),
                  child: Icon(ready ? Icons.system_update : Icons.system_update_alt, color: cs.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('تحديث سينماتي ${info.version}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      Text(
                        _updateLine(um),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: ready
                              ? const Color(0xFF66BB6A)
                              : um.state == UpdateState.failed
                                  ? Colors.redAccent
                                  : um.state == UpdateState.paused
                                      ? Colors.amber
                                      : Colors.white70,
                        ),
                      ),
                      if (inProgress)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, left: 8),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(value: (um.progress ?? 0) > 0 ? um.progress : null, minHeight: 4),
                          ),
                        ),
                    ],
                  ),
                ),
                action,
                IconButton(
                  tooltip: tr('إلغاء'),
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => ready ? UpdateManager.instance.cancel() : _confirmCancelUpdate(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------- التجميع والعرض ----------

  static String _seriesTitle(DownloadRecord r) => r.title.replaceFirst(RegExp(r'\s+S\d+E\d+$'), '');

  static bool _isEpisode(DownloadRecord r) => r.type == 'series' && r.videoId.split(':').length == 3;

  static String _epLabel(DownloadRecord r) {
    final p = r.videoId.split(':');
    return p.length == 3 ? 'الموسم ${p[1]} • الحلقة ${p[2]}' : r.title;
  }

  static int _epOrder(DownloadRecord r) {
    final p = r.videoId.split(':');
    if (p.length != 3) return 0;
    return (int.tryParse(p[1]) ?? 0) * 10000 + (int.tryParse(p[2]) ?? 0);
  }

  List<_Group> _group(List<DownloadRecord> list) {
    final map = <String, _Group>{};
    for (final r in list) {
      final series = _isEpisode(r);
      final key = series ? 'series:${r.videoId.split(':').first}' : r.id;
      final g = map.putIfAbsent(key, () => _Group(key, series ? _seriesTitle(r) : r.title, series, r.poster));
      g.items.add(r);
      g.poster ??= r.poster;
    }
    for (final g in map.values) {
      if (g.isSeries) g.items.sort((a, b) => _epOrder(a).compareTo(_epOrder(b)));
    }
    return map.values.toList();
  }

  Color _statusColor(DownloadRecord r) {
    if (r.isComplete) return const Color(0xFF66BB6A);
    switch (r.taskStatus) {
      case TaskStatus.failed:
      case TaskStatus.notFound:
      case TaskStatus.canceled:
        return Colors.redAccent;
      case TaskStatus.paused:
        return Colors.amber;
      default:
        return r.waitingWifi ? Colors.amber : Colors.white70;
    }
  }

  Widget _thumb(String? poster, {double w = 56, double h = 84}) {
    final ph = Container(
      width: w,
      height: h,
      color: Colors.grey.shade900,
      child: const Icon(Icons.movie, color: Colors.white38),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: poster == null
          ? ph
          : CachedNetworkImage(
              imageUrl: poster,
              width: w,
              height: h,
              fit: BoxFit.cover,
              errorWidget: (_, __, ___) => ph,
            ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, DownloadRecord r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('حذف التنزيل؟'),
        content: Text(_isEpisode(r) ? '${_seriesTitle(r)} • ${_epLabel(r)}' : r.title),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok == true) DownloadManager.instance.remove(r);
  }

  /// زر واحد حسب الحالة (إيقاف / استئناف / إعادة / تشغيل)
  Widget _primaryAction(BuildContext context, DownloadRecord r) {
    final dm = DownloadManager.instance;
    final st = r.taskStatus;
    if (r.isComplete) {
      return IconButton(
        tooltip: tr('تشغيل'),
        icon: const Icon(Icons.play_circle_fill, size: 30),
        onPressed: () => _play(context, r),
      );
    }
    if (st == TaskStatus.running) {
      return IconButton(tooltip: tr('إيقاف مؤقت'), icon: const Icon(Icons.pause_circle_outline, size: 28), onPressed: () => dm.pause(r));
    }
    if (st == TaskStatus.paused) {
      return IconButton(tooltip: tr('استئناف'), icon: const Icon(Icons.play_circle_outline, size: 28), onPressed: () => dm.resume(r));
    }
    if (st == TaskStatus.failed || st == TaskStatus.canceled || st == TaskStatus.notFound) {
      return IconButton(tooltip: tr('إعادة المحاولة'), icon: const Icon(Icons.refresh), onPressed: () => dm.retry(r));
    }
    return const SizedBox(width: 8);
  }

  Widget _menu(BuildContext context, DownloadRecord r) {
    final dm = DownloadManager.instance;
    return PopupMenuButton<String>(
      tooltip: tr('خيارات'),
      onSelected: (v) async {
        if (v == 'watch') {
          _watch(context, r);
        } else if (v == 'scan') {
          final p = await dm.videoPath(r);
          SkipStore.clearScanned(r.videoId);
          ScanQueue.enqueue(r.videoId, p, force: true);
        } else if (v == 'export') {
          _export(context, r);
        } else if (v == 'delete') {
          _confirmDelete(context, r);
        }
      },
      itemBuilder: (_) => [
        if (dm.canWatchNow(r)) const PopupMenuItem(value: 'watch', child: Text('شاهد أثناء التنزيل')),
        if (r.isComplete) const PopupMenuItem(value: 'export', child: Text('حفظ في الهاتف (مع الترجمة)')),
        if (r.isComplete)
          PopupMenuItem(
            value: 'scan',
            enabled: !ScanQueue.isBusyWith(r.videoId),
            child: const Text('فحص المشاهد (إعادة)'),
          ),
        const PopupMenuItem(value: 'delete', child: Text('حذف')),
      ],
    );
  }

  Widget _recordCard(BuildContext context, DownloadRecord r, {bool compact = false}) {
    final dm = DownloadManager.instance;
    final st = r.taskStatus;
    final active = st == TaskStatus.running || st == TaskStatus.paused || st == TaskStatus.enqueued;
    final episode = _isEpisode(r);
    final title = compact ? _epLabel(r) : (episode ? _seriesTitle(r) : r.title);
    final subtitle = (!compact && episode) ? _epLabel(r) : null;
    final scanText = r.isComplete ? ScanQueue.statusText(r.videoId) : '';
    final scanning = r.isComplete && ScanQueue.isBusyWith(r.videoId) && scanText.contains('%');

    return Material(
      color: compact ? Colors.transparent : _card,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: r.isComplete
            ? () => _play(context, r)
            : (dm.canWatchNow(r) ? () => _watch(context, r) : null),
        child: Padding(
          padding: compact ? const EdgeInsets.fromLTRB(16, 8, 4, 8) : const EdgeInsets.fromLTRB(10, 10, 4, 10),
          child: Row(
            children: [
              if (!compact) ...[_thumb(r.poster), const SizedBox(width: 12)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
                    if (subtitle != null)
                      Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.white60)),
                    const SizedBox(height: 4),
                    Text(_statusText(r), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: _statusColor(r))),
                    // تشخيص مؤقت: يبين قيم المحرك الخام. غيّر _showDebug إلى false لإخفائه
                    if (_showDebug && r.isTorrent && !r.isComplete && r.debug.isNotEmpty)
                      Text(r.debug, style: const TextStyle(fontSize: 10, color: Colors.white38)),
                    if (scanText.isNotEmpty)
                      Text(scanText, style: const TextStyle(fontSize: 12, color: Colors.white54)),
                    if (scanning)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: LinearProgressIndicator(minHeight: 3),
                      ),
                    if (active)
                      Padding(
                        padding: const EdgeInsets.only(top: 8, left: 8),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(value: r.progress > 0 ? r.progress : null, minHeight: 4),
                        ),
                      ),
                  ],
                ),
              ),
              _primaryAction(context, r),
              _menu(context, r),
            ],
          ),
        ),
      ),
    );
  }

  Widget _seriesCard(BuildContext context, _Group g) {
    final done = g.items.where((r) => r.isComplete).length;
    return Material(
      color: _card,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey(g.key),
          tilePadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          leading: _thumb(g.poster, w: 48, h: 72),
          title: Text(g.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(
            '${g.items.length} حلقات • $done مكتملة',
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
          childrenPadding: const EdgeInsets.only(bottom: 8),
          children: [for (final r in g.items) _recordCard(context, r, compact: true)],
        ),
      ),
    );
  }

  Widget _list(BuildContext context, List<DownloadRecord> records, String emptyText) {
    if (records.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.download_for_offline_outlined, size: 56, color: Colors.white38),
            const SizedBox(height: 12),
            Text(emptyText, style: const TextStyle(color: Colors.white60)),
          ],
        ),
      );
    }
    final groups = _group(records);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: groups.length,
      itemBuilder: (_, i) {
        final g = groups[i];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: g.isSeries && g.items.length > 1 ? _seriesCard(context, g) : _recordCard(context, g.items.first),
        );
      },
    );
  }

  /// إعدادات التنزيل بورقة سفلية بدل ما تاخذ مكان أعلى القائمة
  void _openSettings(BuildContext context) {
    final dm = DownloadManager.instance;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => AnimatedBuilder(
        animation: dm,
        builder: (_, __) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                title: const Text('التنزيل بالواي فاي فقط'),
                subtitle: const Text('يوقف التنزيل عند الاتصال بالبيانات ويكمل لما يرجع الواي فاي'),
                value: dm.wifiOnly,
                onChanged: (v) => dm.setWifiOnly(v),
              ),
              SwitchListTile(
                title: const Text('تنزيل تسلسلي (شاهد أثناء التنزيل)'),
                subtitle: const Text('يحمّل التورنت من أول الفيلم لآخره. أنسب للمشاهدة المبكرة، وقد يكون أبطأ شوي'),
                value: SettingsStore.sequentialDownload,
                onChanged: (v) async {
                  await SettingsStore.setSequentialDownload(v);
                  dm.refresh();
                },
              ),
              ListTile(
                title: const Text('سرعة رفع التورنت'),
                subtitle: Text(uploadLimitLabel()),
                trailing: Icon(chevronIcon),
                onTap: () async {
                  await showUploadLimitDialog(c);
                  dm.refresh();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dm = DownloadManager.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([dm, ScanQueue.changes, UpdateManager.instance]),
      builder: (context, _) {
        final all = dm.all;
        final um = UpdateManager.instance;
        final updating = um.active && um.state != UpdateState.ready ? 1 : 0;
        final active = all.where((r) => !r.isComplete).toList();
        final done = all.where((r) => r.isComplete).toList();
        return DefaultTabController(
          length: 2,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('التنزيلات'),
              actions: [
                IconButton(
                  tooltip: tr('إعدادات التنزيل'),
                  icon: const Icon(Icons.tune),
                  onPressed: () => _openSettings(context),
                ),
              ],
              bottom: TabBar(
                tabs: [
                  Tab(child: Text('جارٍ (${active.length + updating})')),
                  Tab(child: Text('مكتمل (${done.length})')),
                ],
              ),
            ),
            body: Column(
              children: [
                // كارت التحديث ثابت فوق الصفحتين حتى يبين دايماً
                _updateCard(context),
                Expanded(
                  child: TabBarView(
                    children: [
                      _list(context, active, 'ما كو تنزيلات جارية'),
                      _list(context, done, 'ما كو تنزيلات مكتملة'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
