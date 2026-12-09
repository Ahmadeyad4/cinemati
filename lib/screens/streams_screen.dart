import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/addon.dart';
import '../core/addon_store.dart';
import '../core/models.dart';
import '../core/download_manager.dart';
import '../core/torrent_service.dart';
import '../widgets/shimmer.dart';
import '../widgets/torrent_settings.dart';
import 'addons_screen.dart';
import 'downloads_screen.dart';
import 'player_screen.dart';

const _card = Color(0xFF14141B);

class _AddonStreams {
  final String addon;
  final List<StreamItem> streams;
  final String? error;
  _AddonStreams(this.addon, this.streams, {this.error});
}

/// مصدر واحد بعد استخراج الجودة والحجم والسيدرز من نصوص الإضافة
class _Src {
  final StreamItem s;
  final String addon;
  final String? quality;
  final int qRank; // 4=4K 3=1080 2=720 1=480 0=مجهول
  final String? size;
  final int? seeders;
  final List<String> tags;
  final String fileLine;
  final bool cam;

  _Src._(this.s, this.addon, this.quality, this.qRank, this.size, this.seeders, this.tags, this.fileLine, this.cam);

  bool get playable => s.isDirect || s.isTorrent;

  factory _Src.from(StreamItem s, String addon) {
    final name = (s.name ?? '').replaceAll('\n', ' ');
    final title = s.title ?? '';
    final text = '$name $title'.toLowerCase();

    String? q;
    var r = 0;
    if (RegExp(r'2160|4k|uhd').hasMatch(text)) {
      q = '4K';
      r = 4;
    } else if (text.contains('1080')) {
      q = '1080p';
      r = 3;
    } else if (text.contains('720')) {
      q = '720p';
      r = 2;
    } else if (RegExp(r'480|360').hasMatch(text)) {
      q = '480p';
      r = 1;
    }

    final sz = RegExp(r'(\d+(?:[.,]\d+)?)\s*(gb|mb)', caseSensitive: false).firstMatch(title);
    final size = sz == null ? null : '${sz.group(1)} ${sz.group(2)!.toUpperCase()}';

    final sd = RegExp(r'👤\s*(\d+)').firstMatch(title) ??
        RegExp(r'seed(?:er)?s?\D{0,3}(\d+)', caseSensitive: false).firstMatch(title);
    final seeders = sd == null ? null : int.tryParse(sd.group(1)!);

    final cam = RegExp(r'\bcam\b|hdcam|telesync|\bts\b|camrip').hasMatch(text);
    final tags = <String>[
      if (RegExp(r'dolby.?vision|\bdv\b').hasMatch(text)) 'Dolby Vision' else if (text.contains('hdr')) 'HDR',
      if (RegExp(r'x265|hevc|h\.?265').hasMatch(text)) 'HEVC',
      if (RegExp(r'blu-?ray|bdrip|brrip').hasMatch(text))
        'BluRay'
      else if (RegExp(r'web-?dl|webrip').hasMatch(text))
        'WEB',
    ];

    final lines = title.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    final fileLine = lines.isNotEmpty ? lines.first : name;

    return _Src._(s, addon, q, r, size, seeders, tags, fileLine, cam);
  }
}

/// يسأل كل إضافة تدعم /stream بالتوازي ويعرض النتائج أول بأول (مرتبة حسب الجودة)
class StreamsScreen extends StatefulWidget {
  final String title;
  final String type; // movie | series
  final String videoId; // tt123  أو  tt123:الموسم:الحلقة
  final String? poster;

  /// وضع التنزيل: الضغط على المصدر ينزّله بدل تشغيله
  final bool downloadMode;
  const StreamsScreen({
    super.key,
    required this.title,
    required this.type,
    required this.videoId,
    this.poster,
    this.downloadMode = false,
  });

  @override
  State<StreamsScreen> createState() => _StreamsScreenState();
}

class _StreamsScreenState extends State<StreamsScreen> {
  final List<_AddonStreams> _groups = [];
  bool _manifestsReady = false;
  int _total = 0;
  int _typeFilter = 0; // 0 الكل، 1 مباشر، 2 تورنت
  String? _addonFilter;

  bool get _pending => !_manifestsReady || _groups.length < _total;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final manifests = <AddonManifest>[];
    await Future.wait(AddonStore.urls.map((u) async {
      try {
        manifests.add(await AddonClient.fetchManifest(u));
      } catch (_) {}
    }));
    if (!mounted) return;
    final withStreams = manifests.where((m) => m.hasStreams).toList();
    setState(() {
      _total = withStreams.length;
      _manifestsReady = true;
    });
    for (final m in withStreams) {
      () async {
        try {
          final st = await AddonClient.streams(m, widget.type, widget.videoId);
          if (mounted) setState(() => _groups.add(_AddonStreams(m.name, st)));
        } catch (e) {
          if (mounted) setState(() => _groups.add(_AddonStreams(m.name, const [], error: '$e')));
        }
      }();
    }
  }

  Future<void> _download(StreamItem s) async {
    await DownloadManager.instance.start(
      url: s.url!,
      title: widget.title,
      videoId: widget.videoId,
      type: widget.type,
      poster: widget.poster,
    );
    _showStarted();
  }

  Future<void> _downloadTorrent(StreamItem s) async {
    if (!await confirmTorrentNotice(context) || !mounted) return;
    await DownloadManager.instance.startTorrent(
      magnet: TorrentService.magnetOf(s),
      fileIdx: s.fileIdx,
      title: widget.title,
      videoId: widget.videoId,
      type: widget.type,
      poster: widget.poster,
    );
    _showStarted();
  }

  void _showStarted() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('بدأ التنزيل'),
        action: SnackBarAction(
          label: tr('عرض'),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const DownloadsScreen()),
          ),
        ),
      ),
    );
  }

  void _play(StreamItem s) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          url: s.url!,
          title: widget.title,
          videoId: widget.videoId,
          type: widget.type,
          poster: widget.poster,
        ),
      ),
    );
  }

  /// تورنت: نجهز الرابط المحلي، نشغّل، وبعد الإغلاق ننظف الملفات المؤقتة
  Future<void> _playTorrent(StreamItem s) async {
    if (!await confirmTorrentNotice(context) || !mounted) return;
    final status = ValueNotifier<String>('جاري التجهيز...');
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

    TorrentSession sess;
    try {
      sess = await TorrentService.prepare(
        s,
        onStatus: (m) => status.value = m,
        isCancelled: () => cancelled,
      );
    } catch (e) {
      if (cancelled || !mounted) return;
      Navigator.pop(context); // يسكّر الحوار
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تشغيل التورنت: $e')));
      return;
    }
    if (cancelled || !mounted) {
      TorrentService.stop(sess.torrentId);
      return;
    }
    Navigator.pop(context); // يسكّر الحوار
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          url: sess.url,
          title: widget.title,
          videoId: widget.videoId,
          type: widget.type,
          poster: widget.poster,
          torrentMagnet: TorrentService.magnetOf(s),
          torrentFileIdx: s.fileIdx,
        ),
      ),
    );
    TorrentService.stop(sess.torrentId);
  }

  bool _canDownload(StreamItem s) => s.isTorrent || (s.isDirect && DownloadManager.canDownload(s.url!));

  void _playAny(StreamItem s) {
    if (s.isDirect) {
      _play(s);
    } else if (s.isTorrent) {
      _playTorrent(s);
    }
  }

  void _downloadAny(StreamItem s) {
    if (s.isTorrent) {
      _downloadTorrent(s);
    } else if (s.isDirect && DownloadManager.canDownload(s.url!)) {
      _download(s);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('هذا المصدر ما ينتنزل (بث مباشر HLS)')),
      );
    }
  }

  void _activate(_Src x) => widget.downloadMode ? _downloadAny(x.s) : _playAny(x.s);

  // ---------- ترتيب واختيار الأنسب ----------

  List<_Src> _sources() {
    final list = <_Src>[
      for (final g in _groups)
        for (final st in g.streams) _Src.from(st, g.addon)
    ];
    list.sort((a, b) {
      if (a.playable != b.playable) return a.playable ? -1 : 1;
      if (a.qRank != b.qRank) return b.qRank.compareTo(a.qRank);
      if (a.s.isDirect != b.s.isDirect) return a.s.isDirect ? -1 : 1;
      return (b.seeders ?? 0).compareTo(a.seeders ?? 0);
    });
    return list;
  }

  /// الأنسب: 1080 ثم 720 ثم 4K ثم الأدنى (4K ثقيل للبث)، مباشر قبل التورنت، وتجنّب CAM
  _Src? _best(List<_Src> list) {
    var c = list.where((x) => x.playable && !x.cam).toList();
    if (c.isEmpty) c = list.where((x) => x.playable).toList();
    if (c.isEmpty) return null;
    int score(_Src x) => const {3: 5, 2: 4, 4: 3, 1: 2, 0: 1}[x.qRank]!;
    c.sort((a, b) {
      if (score(a) != score(b)) return score(b).compareTo(score(a));
      if (a.s.isDirect != b.s.isDirect) return a.s.isDirect ? -1 : 1;
      return (b.seeders ?? 0).compareTo(a.seeders ?? 0);
    });
    return c.first;
  }

  // ---------- عناصر الواجهة ----------

  Color _qColor(int r) => switch (r) {
        4 => const Color(0xFFFFB300),
        3 => const Color(0xFF43A047),
        2 => const Color(0xFF1E88E5),
        _ => Colors.grey,
      };

  Widget _chip(String text, {Color? color, IconData? icon}) {
    final c = color ?? Colors.white70;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: (color ?? Colors.white).withOpacity(color == null ? 0.08 : 0.18),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 12, color: c), const SizedBox(width: 3)],
          Text(text, style: TextStyle(fontSize: 11, color: c, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  List<Widget> _chipsFor(_Src x) => [
        if (x.quality != null) _chip(x.quality!, color: _qColor(x.qRank)),
        if (x.cam) _chip('جودة منخفضة', color: Colors.redAccent),
        _chip(x.s.isDirect ? 'مباشر' : (x.s.isTorrent ? 'تورنت' : 'خارجي')),
        if (x.size != null) _chip(x.size!, icon: Icons.sd_storage_outlined),
        if (x.seeders != null) _chip('${x.seeders}', icon: Icons.people_alt_outlined),
        for (final t in x.tags) _chip(t),
      ];

  Widget _bestCard(_Src x) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(
            colors: [scheme.primary.withOpacity(0.28), scheme.primary.withOpacity(0.08)],
          ),
          border: Border.all(color: scheme.primary.withOpacity(0.4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.bolt, color: scheme.primary, size: 20),
              const SizedBox(width: 6),
              const Text('الأنسب', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(width: 8),
              Text(x.addon, style: const TextStyle(fontSize: 12, color: Colors.white54)),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 4, children: _chipsFor(x)),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: Icon(widget.downloadMode ? Icons.download : Icons.play_arrow),
                label: Text(widget.downloadMode ? 'تنزيل الأنسب' : 'تشغيل الأنسب'),
                onPressed: () => _activate(x),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filters(List<_Src> all) {
    final addons = <String>{for (final x in all) x.addon}.toList();
    final nDirect = all.where((x) => x.s.isDirect).length;
    final nTorrent = all.where((x) => x.s.isTorrent).length;
    Widget chip(String label, bool selected, VoidCallback onTap) => Padding(
          padding: const EdgeInsetsDirectional.only(end: 8),
          child: ChoiceChip(label: Text(label), selected: selected, onSelected: (_) => onTap()),
        );
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: [
          chip('الكل (${all.length})', _typeFilter == 0, () => setState(() => _typeFilter = 0)),
          if (nDirect > 0) chip('مباشر ($nDirect)', _typeFilter == 1, () => setState(() => _typeFilter = 1)),
          if (nTorrent > 0) chip('تورنت ($nTorrent)', _typeFilter == 2, () => setState(() => _typeFilter = 2)),
          if (addons.length > 1)
            for (final a in addons)
              chip(a, _addonFilter == a, () => setState(() => _addonFilter = _addonFilter == a ? null : a)),
        ],
      ),
    );
  }

  Widget _tile(_Src x) {
    final st = x.s;
    final canDl = _canDownload(st);
    final icon = st.isDirect ? Icons.play_arrow_rounded : (st.isTorrent ? Icons.cloud_download_outlined : Icons.open_in_new);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Opacity(
        opacity: x.playable ? 1 : 0.5,
        child: Material(
          color: _card,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: x.playable ? () => _activate(x) : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _qColor(x.qRank).withOpacity(0.18),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icon, color: x.qRank == 0 ? Colors.white70 : _qColor(x.qRank)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(spacing: 6, runSpacing: 4, children: _chipsFor(x)),
                        const SizedBox(height: 6),
                        Text(
                          x.fileLine,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: Colors.white70),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          x.playable ? x.addon : '${x.addon} • يفتح بالمتصفح (غير مدعوم)',
                          style: const TextStyle(fontSize: 11, color: Colors.white38),
                        ),
                      ],
                    ),
                  ),
                  if (x.playable)
                    PopupMenuButton<String>(
                      tooltip: tr('خيارات'),
                      onSelected: (v) => v == 'play' ? _playAny(st) : _downloadAny(st),
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'play', child: Text('تشغيل')),
                        if (canDl) PopupMenuItem(value: 'download', child: Text(st.isTorrent ? 'تنزيل التورنت' : 'تنزيل')),
                      ],
                    )
                  else
                    const SizedBox(width: 12),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyState({required String text, bool addAddon = false}) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            const Icon(Icons.search_off, size: 56, color: Colors.white38),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
            if (addAddon) ...[
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                icon: const Icon(Icons.extension),
                label: const Text('فتح الإضافات'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AddonsScreen()),
                ),
              ),
            ],
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final all = _sources();
    final filtered = [
      for (final x in all)
        if ((_typeFilter == 0 || (_typeFilter == 1 && x.s.isDirect) || (_typeFilter == 2 && x.s.isTorrent)) &&
            (_addonFilter == null || x.addon == _addonFilter))
          x
    ];
    final best = _best(filtered);
    final failed = _groups.where((g) => g.error != null).toList();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (widget.downloadMode)
              const Text('اختر مصدراً للتنزيل', style: TextStyle(fontSize: 12, color: Colors.white60)),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          if (_pending)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const LinearProgressIndicator(minHeight: 3),
                  const SizedBox(height: 6),
                  Text(
                    !_manifestsReady ? 'جاري تحميل الإضافات...' : 'جاري البحث بالمصادر (${_groups.length}/$_total)',
                    style: const TextStyle(fontSize: 12, color: Colors.white54),
                  ),
                ],
              ),
            ),
          if (best != null) _bestCard(best),
          if (all.isNotEmpty) _filters(all),
          for (final x in filtered) _tile(x),
          if (all.isNotEmpty && filtered.isEmpty) _emptyState(text: 'ما كو مصادر بهذا الفلتر'),
          if (_pending && all.isEmpty)
            for (var i = 0; i < 3; i++)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: SkeletonBox(height: 84, radius: 12),
              ),
          if (_manifestsReady && _total == 0)
            _emptyState(text: 'ما كو إضافة تدعم المصادر.\nأضف إضافة من شاشة الإضافات.', addAddon: true),
          if (!_pending && _total > 0 && all.isEmpty && failed.length < _groups.length)
            _emptyState(text: 'ما لكينا مصادر لهذا العنوان بالإضافات الحالية'),
          if (failed.isNotEmpty)
            ExpansionTile(
              title: Text('تعذّر الجلب من ${failed.length} إضافة', style: const TextStyle(fontSize: 13, color: Colors.white60)),
              children: [
                for (final g in failed)
                  ListTile(
                    dense: true,
                    title: Text(g.addon),
                    subtitle: Text(g.error!, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
