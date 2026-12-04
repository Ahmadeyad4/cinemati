import 'dart:async';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../core/addon.dart';
import '../core/addon_store.dart';
import '../core/models.dart';
import '../core/progress_store.dart';
import '../core/settings_store.dart';
import '../core/subtitle_cues.dart';

/// المشغّل. الريموت:
/// OK = تشغيل/إيقاف | يمين/يسار = ±10 ثواني | فوق = الصوت والترجمة | تحت = إظهار/إخفاء الأزرار
class PlayerScreen extends StatefulWidget {
  final String url;
  final String title;
  final String videoId;
  final String type; // movie | series
  final String? subtitlePath; // ترجمة محفوظة للتشغيل بدون إنترنت
  final String? poster; // لصف متابعة المشاهدة
  const PlayerScreen({
    super.key,
    required this.url,
    required this.title,
    required this.videoId,
    required this.type,
    this.subtitlePath,
    this.poster,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player = Player();
  late final VideoController _video = VideoController(_player);
  final _focus = FocusNode();
  final List<StreamSubscription> _subs = [];
  Timer? _hideTimer;
  Timer? _saveTimer;

  bool _controls = true;
  bool _playing = true;
  bool _buffering = true;
  bool _resumed = false;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  String? _error;
  List<SubtitleItem> _extSubs = [];
  bool _loadingSubs = true;
  double _subDelay = 0; // ثواني (موجب = الترجمة تتأخر)
  double _subSize = SettingsStore.subtitleSize;
  List<String> _primaryLines = []; // الترجمة الأساسية (من mpv)
  List<SubtitleCue> _cues2 = []; // الترجمة الثانية (نقراها احنا)
  String? _label2;
  bool _loading2 = false;
  double _delay2 = 0;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(
        [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    _subs.addAll([
      _player.stream.playing.listen((v) => _set(() => _playing = v)),
      _player.stream.buffering.listen((v) => _set(() => _buffering = v)),
      _player.stream.position.listen((v) => _set(() => _pos = v)),
      _player.stream.duration.listen(_onDuration),
      _player.stream.error.listen((e) => _set(() => _error = e)),
      _player.stream.subtitle.listen((v) => _set(() => _primaryLines = v)),
    ]);

    _player.open(Media(widget.url));
    _loadExternalSubs();
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _save());
    _scheduleHide();
  }

  /// خصائص mpv مباشرة (sub-delay, sub-codepage ...)
  void _setMpv(String name, String value) {
    try {
      final r = (_player.platform as dynamic).setProperty(name, value);
      if (r is Future) r.catchError((_) {});
    } catch (_) {}
  }

  /// يسأل كل إضافة تدعم subtitles، والعربي يطلع أول
  Future<void> _loadExternalSubs() async {
    // ملفات عربية كثير منها windows-1256: نجرب UTF-8 وإذا فشل cp1256
    _setMpv('sub-codepage', 'utf8:cp1256');
    final manifests = <AddonManifest>[];
    await Future.wait(AddonStore.urls.map((u) async {
      try {
        manifests.add(await AddonClient.fetchManifest(u));
      } catch (_) {}
    }));
    final all = <SubtitleItem>[];
    await Future.wait(manifests.where((m) => m.hasSubtitles).map((m) async {
      try {
        all.addAll(await AddonClient.subtitles(m, widget.type, widget.videoId));
      } catch (_) {}
    }));
    all.sort((a, b) => (a.isArabic ? 0 : 1).compareTo(b.isArabic ? 0 : 1));
    _set(() {
      _extSubs = all.take(40).toList();
      _loadingSubs = false;
    });
  }

  void _applyDelay(double v, void Function(VoidCallback) setD) {
    setD(() => _subDelay = double.parse(v.toStringAsFixed(1)));
    _setMpv('sub-delay', _subDelay.toStringAsFixed(1));
  }

  void _applySize(double v, void Function(VoidCallback) setD) {
    setD(() => _subSize = v.clamp(20.0, 60.0));
    _set(() {});
    SettingsStore.setSubtitleSize(_subSize);
  }

  Future<void> _pickLocalSubtitle() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt', 'vtt', 'ass', 'ssa'],
    );
    final f = res?.files.single;
    if (f?.path == null) return;
    await _player.setSubtitleTrack(SubtitleTrack.uri(f!.path!, title: f.name));
  }

  void _snack(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _setSecondary({String? url, String? path, required String label}) async {
    _set(() => _loading2 = true);
    try {
      final cues = await SubtitleLoader.load(url: url, path: path);
      if (cues.isEmpty) throw Exception('empty');
      _set(() {
        _cues2 = cues;
        _label2 = label;
      });
    } catch (_) {
      _snack('تعذر قراءة الترجمة الثانية (المدعوم srt و vtt)');
    }
    _set(() => _loading2 = false);
  }

  void _clearSecondary() => _set(() {
        _cues2 = [];
        _label2 = null;
      });

  Future<void> _pickSecondaryFile() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt', 'vtt'],
    );
    final f = res?.files.single;
    if (f?.path == null) return;
    await _setSecondary(path: f!.path!, label: f.name);
  }

  void _applyDelay2(double v, void Function(VoidCallback) setD) {
    setD(() => _delay2 = double.parse(v.toStringAsFixed(1)));
    _set(() {});
  }

  Future<void> _showSecondary() async {
    // الإنجليزي أول لأن الغالب الأساسية تكون عربي
    int rank(SubtitleItem x) {
      final l = x.lang.toLowerCase();
      if (l == 'eng' || l == 'en') return 0;
      return x.isArabic ? 1 : 2;
    }

    final list = [..._extSubs]..sort((a, b) => rank(a).compareTo(rank(b)));
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (ctx, setD) => SimpleDialog(
            title: const Text('الترجمة الثانية (بنفس الوقت)'),
            children: [
              ListTile(
                leading: const Icon(Icons.block),
                title: const Text('بدون'),
                selected: _label2 == null,
                onTap: () {
                  _clearSecondary();
                  Navigator.pop(ctx);
                },
              ),
              if (_loadingSubs)
                const ListTile(title: Text('جاري البحث عن ترجمات...'))
              else
                for (var i = 0; i < list.length; i++)
                  ListTile(
                    title: Text('${list[i].label} ${i + 1}'),
                    onTap: () {
                      Navigator.pop(ctx);
                      _setSecondary(url: list[i].url, label: list[i].label);
                    },
                  ),
              ListTile(
                leading: const Icon(Icons.folder_open),
                title: const Text('اختيار ملف ترجمة (srt / vtt)'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickSecondaryFile();
                },
              ),
              _section('ضبط توقيتها'),
              _adjustRow(
                'التوقيت: ${_delay2.toStringAsFixed(1)} ث',
                () => _applyDelay2(_delay2 - 0.5, setD),
                () => _applyDelay2(_delay2 + 0.5, setD),
                () => _applyDelay2(0, setD),
              ),
            ],
          ),
        ),
      ),
    );
    _focus.requestFocus();
  }

  TextDirection _dir(String t) =>
      RegExp(r'[\u0600-\u06FF]').hasMatch(t) ? TextDirection.rtl : TextDirection.ltr;

  Widget _subLine(String text, double size, Color color) => Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0x99000000),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          text,
          textAlign: TextAlign.center,
          textDirection: _dir(text),
          style: TextStyle(fontSize: size, height: 1.3, color: color, fontWeight: FontWeight.w500),
        ),
      );

  /// نرسم الترجمتين احنا (الثانية فوق الأساسية) حتى تنعرضون مع بعض
  Widget _subtitleLayer() {
    final primary = _primaryLines.where((l) => l.trim().isNotEmpty).join('\n');
    final second = _cues2.isEmpty
        ? ''
        : SubtitleLoader.textAt(_cues2, _pos - Duration(milliseconds: (_delay2 * 1000).round()));
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 200),
      left: 16,
      right: 16,
      bottom: _controls ? 130 : 32,
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (second.isNotEmpty) _subLine(second, _subSize * 0.85, const Color(0xFFFFE082)),
            if (primary.isNotEmpty) _subLine(primary, _subSize, Colors.white),
          ],
        ),
      ),
    );
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
        child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold)),
      );

  Widget _adjustRow(String text, VoidCallback minus, VoidCallback plus, VoidCallback reset) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(children: [
          Expanded(child: Text(text)),
          IconButton(icon: const Icon(Icons.remove), onPressed: minus),
          IconButton(icon: const Icon(Icons.add), onPressed: plus),
          IconButton(icon: const Icon(Icons.restart_alt), onPressed: reset),
        ]),
      );

  void _set(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  /// أول ما نعرف مدة الفيديو، نكمل من آخر موضع محفوظ
  void _onDuration(Duration d) {
    _set(() => _dur = d);
    if (!_resumed && d > Duration.zero) {
      _resumed = true;
      final sp = widget.subtitlePath;
      if (sp != null) {
        _player.setSubtitleTrack(SubtitleTrack.uri(sp, title: 'عربي (محفوظة)', language: 'ara'));
      }
      final saved = ProgressStore.read(widget.videoId);
      if (saved != null && saved > 10000) _player.seek(Duration(milliseconds: saved));
    }
  }

  void _save() {
    if (_dur.inSeconds < 60) return;
    final p = _player.state.position;
    if (p.inMilliseconds > _dur.inMilliseconds * 0.95) {
      ProgressStore.clear(widget.videoId); // خلّص المشاهدة
    } else {
      ProgressStore.save(widget.videoId, p.inMilliseconds);
      // روابط التورنت المحلية تموت بعد إغلاق المشغّل، فما نحفظها بالمتابعة
      if (p.inSeconds > 10 && !widget.url.startsWith('http://127.0.0.1')) {
        ProgressStore.saveWatching(
          videoId: widget.videoId,
          title: widget.title,
          type: widget.type,
          url: widget.url,
          poster: widget.poster,
          posMs: p.inMilliseconds,
          durMs: _dur.inMilliseconds,
        );
      }
    }
  }

  void _showControls() {
    _set(() => _controls = true);
    _scheduleHide();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _playing) setState(() => _controls = false);
    });
  }

  void _seekBy(int seconds) {
    var target = _pos + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (_dur > Duration.zero && target > _dur) target = _dur;
    _player.seek(target);
    _showControls();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.space ||
        k == LogicalKeyboardKey.gameButtonA ||
        k == LogicalKeyboardKey.mediaPlayPause) {
      _player.playOrPause();
      _showControls();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlay) {
      _player.play();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPause) {
      _player.pause();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaRewind) {
      _seekBy(-10);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(10);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      _showTracks();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      _controls ? setState(() => _controls = false) : _showControls();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  String _label(String id, String? title, String? language) {
    if (id == 'auto') return 'تلقائي';
    if (id == 'no') return 'بدون';
    final t = [title, language].where((x) => x != null && x.isNotEmpty).join(' • ');
    return t.isEmpty ? 'مسار $id' : t;
  }

  Future<void> _showTracks() async {
    final tracks = _player.state.tracks;
    final cur = _player.state.track;
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (ctx, setD) => SimpleDialog(
            title: const Text('الصوت والترجمة'),
            children: [
              _section('الصوت'),
              for (final t in tracks.audio)
                ListTile(
                  selected: t == cur.audio,
                  title: Text(_label(t.id, t.title, t.language)),
                  onTap: () {
                    _player.setAudioTrack(t);
                    Navigator.pop(ctx);
                  },
                ),
              _section('الترجمة المدمجة'),
              for (final t in tracks.subtitle)
                ListTile(
                  selected: t == cur.subtitle,
                  title: Text(_label(t.id, t.title, t.language)),
                  onTap: () {
                    _player.setSubtitleTrack(t);
                    Navigator.pop(ctx);
                  },
                ),
              _section('ترجمات خارجية'),
              if (_loadingSubs)
                const ListTile(title: Text('جاري البحث عن ترجمات...'))
              else if (_extSubs.isEmpty)
                const ListTile(title: Text('ما لقيت ترجمات من الإضافات'))
              else
                for (var i = 0; i < _extSubs.length; i++)
                  ListTile(
                    title: Text('${_extSubs[i].label} ${i + 1}'),
                    onTap: () {
                      final x = _extSubs[i];
                      _player.setSubtitleTrack(SubtitleTrack.uri(x.url, title: x.label, language: x.lang));
                      Navigator.pop(ctx);
                    },
                  ),
              ListTile(
                leading: const Icon(Icons.folder_open),
                title: const Text('اختيار ملف ترجمة من الجهاز'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickLocalSubtitle();
                },
              ),
              _section('ترجمة ثانية'),
              ListTile(
                leading: const Icon(Icons.layers),
                title: const Text('عرض ترجمتين بنفس الوقت'),
                subtitle: Text(_loading2 ? 'جاري التحميل...' : (_label2 ?? 'غير مفعّلة')),
                onTap: () {
                  Navigator.pop(ctx);
                  _showSecondary();
                },
              ),
              _section('ضبط الترجمة'),
              _adjustRow(
                'التوقيت: ${_subDelay.toStringAsFixed(1)} ث',
                () => _applyDelay(_subDelay - 0.5, setD),
                () => _applyDelay(_subDelay + 0.5, setD),
                () => _applyDelay(0, setD),
              ),
              _adjustRow(
                'الحجم: ${_subSize.round()}',
                () => _applySize(_subSize - 4, setD),
                () => _applySize(_subSize + 4, setD),
                () => _applySize(34, setD),
              ),
            ],
          ),
        ),
      ),
    );
    _focus.requestFocus(); // نرجّع الريموت للمشغّل
  }

  String _fmt(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    final m = two(d.inMinutes.remainder(60));
    final s = two(d.inSeconds.remainder(60));
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  Widget _overlay() {
    final maxMs = _dur.inMilliseconds > 0 ? _dur.inMilliseconds.toDouble() : 1.0;
    final value = _pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black87, Colors.transparent, Colors.black87],
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(children: [
            IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context)),
            Expanded(
              child: Text(widget.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18)),
            ),
            IconButton(icon: const Icon(Icons.subtitles_outlined), onPressed: _showTracks),
          ]),
          Column(children: [
            Slider(
              value: value,
              max: maxMs,
              onChanged: (v) => _player.seek(Duration(milliseconds: v.round())),
            ),
            Row(children: [
              Text(_fmt(_pos)),
              const Spacer(),
              IconButton(iconSize: 32, icon: const Icon(Icons.replay_10), onPressed: () => _seekBy(-10)),
              IconButton(
                iconSize: 48,
                icon: Icon(_playing ? Icons.pause_circle : Icons.play_circle),
                onPressed: _player.playOrPause,
              ),
              IconButton(iconSize: 32, icon: const Icon(Icons.forward_10), onPressed: () => _seekBy(10)),
              const Spacer(),
              Text(_fmt(_dur)),
            ]),
          ]),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _save();
    _player.dispose();
    _focus.dispose();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // أزرار المشغّل تبقى LTR حتى لو التطبيق RTL
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _controls ? setState(() => _controls = false) : _showControls(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // اتجاه RTL هنا فقط حتى تنعرض الترجمة العربية بعلامات الترقيم الصحيحة
                Directionality(
                  textDirection: TextDirection.rtl,
                  child: Video(
                    controller: _video,
                    controls: NoVideoControls,
                    subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
                  ),
                ),
                _subtitleLayer(),
                if (_buffering && _error == null) const Center(child: CircularProgressIndicator()),
                if (_error != null)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('تعذر التشغيل: $_error', textAlign: TextAlign.center),
                    ),
                  ),
                IgnorePointer(
                  ignoring: !_controls,
                  child: ExcludeFocus(
                    child: AnimatedOpacity(
                      opacity: _controls ? 1 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: _overlay(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
