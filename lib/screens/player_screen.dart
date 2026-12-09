import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../core/addon.dart';
import '../core/addon_store.dart';
import '../core/models.dart';
import '../core/progress_store.dart';
import '../core/settings_store.dart';
import '../core/skip_store.dart';
import '../core/trakt.dart';
import '../core/trakt_history.dart';
import '../core/updater.dart';
import '../core/auto_scan.dart';
import '../core/scan_queue.dart';
import '../core/subtitle_cues.dart';
import '../core/subtitle_pick.dart';
import 'streams_screen.dart';

/// المشغّل. الريموت:
/// OK = تشغيل/إيقاف | يمين/يسار = ±10 ثواني | فوق = الصوت والترجمة | تحت = إظهار/إخفاء الأزرار
class PlayerScreen extends StatefulWidget {
  final String url;
  final String title;
  final String videoId;
  final String type; // movie | series
  final String? subtitlePath; // ترجمة محفوظة للتشغيل بدون إنترنت
  final String? subtitlePath2; // الترجمة الثانية المحفوظة
  final String? poster; // لصف متابعة المشاهدة
  final int? startMs; // موضع البدء (من بطاقة متابعة المشاهدة)
  final String? torrentMagnet; // لو التشغيل تورنت: نحفظ الـ magnet بدل الرابط المحلي
  final int? torrentFileIdx;
  const PlayerScreen({
    super.key,
    required this.url,
    required this.title,
    required this.videoId,
    required this.type,
    this.subtitlePath,
    this.subtitlePath2,
    this.poster,
    this.startMs,
    this.torrentMagnet,
    this.torrentFileIdx,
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
  Timer? _resumeTimer;
  // يرسل حالة التشغيل لـ Trakt (إذا مسجّل دخول)
  late final TraktScrobble? _scrobble = Trakt.loggedIn ? TraktScrobble(widget.videoId, widget.type) : null;

  bool _controls = true;
  bool _playing = true;
  bool _buffering = true;
  bool _resumed = false;
  late List<SkipRange> _skips = SkipStore.read(widget.videoId);
  final ValueNotifier<double?> _scanProg = ValueNotifier(null); // null = ما يفحص
  Duration? _markStart; // بداية مشهد يدوي قيد التحديد
  DateTime _lastSkip = DateTime.fromMillisecondsSinceEpoch(0);
  int _fitMode = SettingsStore.videoFit; // 0 contain | 1 cover | 2 fill
  static const _fits = [BoxFit.contain, BoxFit.cover, BoxFit.fill];
  static const _fitNames = ['حجم أصلي', 'ملء الشاشة', 'تمديد'];
  Duration? _resumeTarget; // موضع المتابعة المنتظر؛ ما نحفظ شي قبل ما يوصله المشغّل
  int _resumeTries = 0;
  int? _protectMs; // موضع قديم محمي من الاستبدال
  DateTime _lastResumeTry = DateTime.fromMillisecondsSinceEpoch(0);
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  String? _error;
  List<SubtitleItem> _extSubs = [];
  bool _loadingSubs = true;
  double _subDelay = 0; // ثواني (موجب = الترجمة تتأخر)
  double _subSize = SettingsStore.subtitleSize;
  int _subColorIdx = SettingsStore.subColor;
  int _subBg = SettingsStore.subBg;
  bool _subOutline = SettingsStore.subOutline;
  bool _subBold = SettingsStore.subBold;
  static const _subColors = [
    Colors.white,
    Color(0xFFFFEB3B),
    Color(0xFF80DEEA),
    Color(0xFFA5D6A7),
    Color(0xFFFFB74D),
  ];
  static const _subColorNames = ['أبيض', 'أصفر', 'سماوي', 'أخضر', 'برتقالي'];
  static const _subBgNames = ['بدون خلفية', 'خلفية شفافة', 'خلفية سوداء'];
  List<String> _primaryLines = []; // الترجمة الأساسية (من mpv)
  List<SubtitleCue> _cues2 = []; // الترجمة الثانية (نقراها احنا)
  String? _label2;
  bool _userClear2 = false; // المستخدم شال الترجمة الثانية بنفسه
  bool _loading2 = false;
  double _delay2 = 0;
  bool _autoSubDone = false; // اخترنا ترجمة تلقائياً (أو ما نحتاج)
  bool _userPicked = false; // المستخدم اختار بنفسه: ما نغيّر
  String? _activeSubLabel;
  String? _activeExtUrl;

  // ── سرعة التشغيل والإيماءات والحلقة التالية ──
  double _rate = 1.0;
  static const _rates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
  double _volume = 100; // صوت المشغّل 0..100
  double _dim = 0; // تعتيم برمجي 0..0.8 (يقلّل السطوع فقط، لا يتجاوز سطوع النظام)
  Offset _tapPos = Offset.zero;
  bool _dragVolume = false; // السحب بالنصف الأيمن = صوت، الأيسر = سطوع
  bool _nextDismissed = false;

  @override
  void initState() {
    super.initState();
    ScanQueue.playersOpen++;
    SystemChrome.setPreferredOrientations(
        [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    _subs.addAll([
      _player.stream.playing.listen((v) => _set(() => _playing = v)),
      _player.stream.buffering.listen((v) => _set(() => _buffering = v)),
      _player.stream.position.listen((v) {
        _set(() => _pos = v);
        _checkSkip(v);
      }),
      _player.stream.duration.listen(_onDuration),
      _player.stream.error.listen((e) => _set(() => _error = e)),
      _player.stream.subtitle.listen((v) => _set(() => _primaryLines = v)),
      _player.stream.tracks.listen((_) => _autoSelectSubtitle()),
    ]);

    // نبدأ مباشرة من آخر موضع محفوظ (mpv يتعامل معه أضمن من seek بعد التشغيل)
    final stored = ProgressStore.read(widget.videoId) ?? 0;
    final saved = math.max(stored, widget.startMs ?? 0); // نأخذ الأكبر (بطاقة المتابعة أو المحفوظ)
    Duration? start;
    if (saved != null && saved > 10000) {
      _resumeTarget = Duration(milliseconds: saved);
      start = _resumeTarget;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _toast('المتابعة من ${_fmt(_resumeTarget ?? Duration.zero)} • v${Updater.appVersion}');
      });
    }
    _player.open(start == null ? Media(widget.url) : Media(widget.url, start: start));
    if (start != null) _startResumeLoop(start);
    _loadExternalSubs();
    if (widget.subtitlePath2 != null) _autoSecondary(); // المحفوظة: بدون انتظار الإضافات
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
    // نشيل المكرر ونرتبها حسب اللغة (العربي أول)؛ العرض يقسّمها ويحدد العدد
    final g = SubtitlePick.group(all, perLang: 12, otherMax: 40);
    _set(() {
      _extSubs = [...g.arabic, ...g.english, ...g.other];
      _loadingSubs = false;
    });
    await Future.delayed(const Duration(seconds: 2)); // نعطي المدمجة فرصة تنقرأ أول
    _autoSelectSubtitle(finalTry: true);
    _autoSecondary();
  }

  /// يفعّل الترجمة الثانية تلقائياً: المحفوظة مع الفيلم، أو حسب لغتها المفضلة
  Future<void> _autoSecondary() async {
    if (_cues2.isNotEmpty || _userClear2 || _loading2) return;
    final saved = widget.subtitlePath2;
    if (saved != null) {
      await _setSecondary(path: saved, label: tr('الترجمة الثانية'), remember: false);
      return;
    }
    final pref2 = SettingsStore.subtitleLang2;
    if (pref2 == 'off') return;
    final cand = SubtitlePick.forLang(_extSubs, pref2);
    if (cand.isEmpty) return;
    await _setSecondary(url: cand.first.url, label: cand.first.label, lang: cand.first.lang);
  }

  String _trackName(SubtitleTrack t) {
    if (t.id == 'no') return 'بدون';
    if (t.id == 'auto') return 'تلقائي';
    final n = SubtitlePick.normLang(t.language);
    final lang = n == 'ara' ? 'عربي' : (n == 'eng' ? 'إنجليزي' : (t.language ?? ''));
    final name = [lang, t.title].where((x) => x != null && x.isNotEmpty).join(' • ');
    return name.isEmpty ? 'مسار ${t.id}' : name;
  }

  /// يختار الترجمة تلقائياً حسب اللغة المفضلة: المدمجة أول، وبعدها الخارجية
  void _autoSelectSubtitle({bool finalTry = false}) {
    if (_autoSubDone || _userPicked) return;
    if (widget.subtitlePath != null) {
      _autoSubDone = true; // الترجمة المحفوظة تنفعّل لحالها
      return;
    }
    final pref = SettingsStore.subtitleLang;
    if (pref == 'off') {
      _autoSubDone = true;
      return;
    }
    for (final t in _player.state.tracks.subtitle) {
      if (t.id == 'auto' || t.id == 'no') continue;
      if (SubtitlePick.matchesTrack(t.language, t.title, pref)) {
        _autoSubDone = true;
        _player.setSubtitleTrack(t);
        final name = '${_trackName(t)} (مدمجة)';
        _set(() => _activeSubLabel = name);
        _snack('الترجمة: $name');
        return;
      }
    }
    if (!finalTry) return;
    _autoSubDone = true;
    final cand = SubtitlePick.forLang(_extSubs, pref);
    if (cand.isNotEmpty) {
      final x = cand.first;
      _player.setSubtitleTrack(SubtitleTrack.uri(x.url, title: x.label, language: x.lang));
      _set(() {
        _activeExtUrl = x.url;
        _activeSubLabel = x.label;
      });
      _snack('الترجمة: ${x.label}');
    } else {
      _snack('ما لقيت ترجمة ${SubtitlePick.langName(pref)}، اختر من القائمة');
    }
  }

  Future<void> _useEmbedded(SubtitleTrack t) async {
    await _player.setSubtitleTrack(t);
    _userPicked = true;
    _activeExtUrl = null;
    final off = t.id == 'no';
    _set(() => _activeSubLabel = off ? null : _trackName(t));
    if (off) {
      SettingsStore.setSubtitleLang('off');
    } else {
      final l = SubtitlePick.normLang(t.language);
      if (l.isNotEmpty) SettingsStore.setSubtitleLang(l);
    }
  }

  Future<void> _useExternal(SubtitleItem x) async {
    await _player.setSubtitleTrack(SubtitleTrack.uri(x.url, title: x.label, language: x.lang));
    _userPicked = true;
    _set(() {
      _activeExtUrl = x.url;
      _activeSubLabel = x.label;
    });
    final l = SubtitlePick.normLang(x.lang);
    if (l.isNotEmpty) SettingsStore.setSubtitleLang(l);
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
    _userPicked = true;
    _set(() {
      _activeExtUrl = null;
      _activeSubLabel = f.name;
    });
  }

  void _snack(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _setSecondary({String? url, String? path, required String label, String? lang, bool remember = true}) async {
    _set(() => _loading2 = true);
    try {
      final cues = await SubtitleLoader.load(url: url, path: path);
      if (cues.isEmpty) throw Exception('empty');
      _set(() {
        _cues2 = cues;
        _label2 = label;
        _userClear2 = false;
      });
      final l = SubtitlePick.normLang(lang);
      if (remember && l.isNotEmpty) SettingsStore.setSubtitleLang2(l);
    } catch (_) {
      _snack('تعذر قراءة الترجمة الثانية (المدعوم srt و vtt)');
    }
    _set(() => _loading2 = false);
  }

  void _clearSecondary() {
    _userClear2 = true;
    SettingsStore.setSubtitleLang2('off');
    _set(() {
      _cues2 = [];
      _label2 = null;
    });
  }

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
    final g = SubtitlePick.group(_extSubs);
    final list = [...g.english, ...g.arabic, ...g.other];
    final names = SubtitlePick.labels(list);
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: L10n.dir,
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
                    title: Text(names[list[i].url] ?? list[i].label),
                    onTap: () {
                      Navigator.pop(ctx);
                      _setSecondary(url: list[i].url, label: list[i].label, lang: list[i].lang);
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

  Widget _subLine(String text, double size, Color color) {
    final weight = _subBold ? FontWeight.w800 : FontWeight.w500;
    final bg = const [Colors.transparent, Color(0x99000000), Color(0xFF000000)][_subBg.clamp(0, 2)];
    Widget t = Text(
      text,
      textAlign: TextAlign.center,
      textDirection: _dir(text),
      style: TextStyle(fontSize: size, height: 1.3, color: color, fontWeight: weight),
    );
    if (_subOutline) {
      // حدود سوداء: نرسم النص مرتين (خط خارجي ثم التعبئة فوقه)
      t = Stack(children: [
        Text(
          text,
          textAlign: TextAlign.center,
          textDirection: _dir(text),
          style: TextStyle(
            fontSize: size,
            height: 1.3,
            fontWeight: weight,
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = size * 0.14
              ..strokeJoin = StrokeJoin.round
              ..color = Colors.black,
          ),
        ),
        t,
      ]);
    }
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: t,
    );
  }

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
            if (second.isNotEmpty)
              _subLine(second, _subSize * 0.85,
                  _subColorIdx == 1 ? const Color(0xFF80DEEA) : const Color(0xFFFFE082)),
            if (primary.isNotEmpty) _subLine(primary, _subSize, _subColors[_subColorIdx]),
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
        _autoSubDone = true;
        _set(() => _activeSubLabel = 'عربي (محفوظة)');
      }
      // الاحتياط: لو start ما اشتغل، _checkResume يعيد القفز لين يوصل
      _lastResumeTry = DateTime.now();

      // ما كو تقدّم محلي: نشوف إذا وقّفت هذا الفيلم/الحلقة على جهاز ثاني (Trakt)
      if (_resumeTarget == null && d.inSeconds >= 60) {
        final f = TraktHistory.remoteFraction(widget.videoId);
        if (f != null) {
          TraktHistory.dropRemote(widget.videoId);
          final target = Duration(milliseconds: (d.inMilliseconds * f).round());
          if (target.inSeconds > 10 && f < 0.95) {
            _resumeTarget = target;
            _startResumeLoop(target);
            _toast('المتابعة من ${_fmt(target)} (من Trakt)');
          }
        }
      }
    }
  }

  /// حلقة مؤقت مستقلة (ما تعتمد على أحداث الموضع): كل ثانية نتأكد وصلنا للموضع المحفوظ،
  /// وإذا لا نعيد القفز بطريقتين مختلفتين بالتناوب لين ينجح (أو نستسلم بعد ~40 ثانية).
  void _startResumeLoop(Duration target) {
    var tries = 0;
    _resumeTimer?.cancel();
    _resumeTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final pos = _player.state.position;
      if (pos >= target - const Duration(seconds: 5)) {
        t.cancel();
        _resumeTarget = null;
        _toast('تم الانتقال إلى ${_fmt(pos)}');
        return;
      }
      if (_player.state.duration == Duration.zero) return; // الملف لسه ما انفتح
      if (++tries > 40) {
        t.cancel();
        _protectMs = target.inMilliseconds; // ما نكتب فوق الموضع القديم
        _resumeTarget = null;
        _toast('تعذر الانتقال لآخر موضع (${_fmt(target)})');
        return;
      }
      if (tries.isOdd) {
        _player.seek(target);
      } else {
        _setMpv('time-pos', (target.inMilliseconds / 1000).toStringAsFixed(1));
      }
    });
  }

  /// يخبر Trakt بالتشغيل/الإيقاف المؤقت (يرسل بس عند تغيّر الحالة)
  void _scrobbleTick(Duration p) {
    final s = _scrobble;
    if (s == null || _dur.inMilliseconds <= 0) return;
    s.update(playing: _playing, pct: p.inMilliseconds * 100 / _dur.inMilliseconds);
  }

  void _save() {
    if (_dur.inSeconds < 60) return;
    if (_resumeTarget != null) return; // لا نكتب فوق الموضع القديم قبل ما نكمل منه
    final prot = _protectMs;
    if (prot != null) {
      if (_player.state.position.inMilliseconds < prot - 5000) return;
      _protectMs = null;
    }
    final p = _player.state.position;
    _scrobbleTick(p);
    if (p.inMilliseconds > _dur.inMilliseconds * 0.95) {
      ProgressStore.clear(widget.videoId); // خلّص المشاهدة
    } else {
      ProgressStore.save(widget.videoId, p.inMilliseconds);
      // روابط التورنت المحلية تموت بعد إغلاق المشغّل: نحفظ الـ magnet بدلها لو عندنا
      final magnet = widget.torrentMagnet;
      final isLocalLink = widget.url.startsWith('http://127.0.0.1');
      if (p.inSeconds > 10 && (magnet != null || !isLocalLink)) {
        ProgressStore.saveWatching(
          videoId: widget.videoId,
          title: widget.title,
          type: widget.type,
          url: magnet ?? widget.url,
          fileIdx: magnet != null ? widget.torrentFileIdx : null,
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

  void _seekBy(int seconds, {bool showControls = true}) {
    var target = _pos + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (_dur > Duration.zero && target > _dur) target = _dur;
    _player.seek(target);
    if (showControls) _showControls();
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

  Widget _subTile(String title, {required bool selected, required VoidCallback onTap}) => ListTile(
        dense: true,
        selected: selected,
        title: Text(title),
        trailing: selected ? const Icon(Icons.check, size: 18) : null,
        onTap: onTap,
      );

  /// تبويب الترجمة: عربي ثم إنجليزي، واللغات الثانية مطوية
  List<Widget> _subtitleTab(BuildContext ctx) {
    final cur = _player.state.track.subtitle;
    final embedded = _player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
    final g = SubtitlePick.group(_extSubs);
    final names = SubtitlePick.labels([...g.arabic, ...g.english, ...g.other]);

    final embAr = embedded.where((t) => SubtitlePick.matchesTrack(t.language, t.title, 'ara')).toList();
    final embEn = embedded.where((t) => SubtitlePick.matchesTrack(t.language, t.title, 'eng')).toList();
    final embOther = embedded.where((t) => !embAr.contains(t) && !embEn.contains(t)).toList();

    Widget embTile(SubtitleTrack t) => _subTile(
          '${_trackName(t)} (مدمجة)',
          selected: t == cur,
          onTap: () {
            Navigator.pop(ctx);
            _useEmbedded(t);
          },
        );
    Widget extTile(SubtitleItem x) => _subTile(
          names[x.url] ?? x.label,
          selected: _activeExtUrl == x.url,
          onTap: () {
            Navigator.pop(ctx);
            _useExternal(x);
          },
        );

    final curName = _activeSubLabel ??
        (cur.id == 'no' ? 'بدون' : (cur.id == 'auto' ? 'تلقائي' : _trackName(cur)));
    final otherCount = embOther.length + g.other.length;
    final hasMain = embAr.isNotEmpty || embEn.isNotEmpty || g.arabic.isNotEmpty || g.english.isNotEmpty;

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
        child: Text('الحالية: $curName'),
      ),
      _subTile(
        'بدون ترجمة',
        selected: cur.id == 'no',
        onTap: () {
          Navigator.pop(ctx);
          _useEmbedded(SubtitleTrack.no());
        },
      ),
      if (embAr.isNotEmpty || g.arabic.isNotEmpty) ...[
        _section('عربي'),
        for (final t in embAr) embTile(t),
        for (final x in g.arabic) extTile(x),
      ],
      if (embEn.isNotEmpty || g.english.isNotEmpty) ...[
        _section('إنجليزي'),
        for (final t in embEn) embTile(t),
        for (final x in g.english) extTile(x),
      ],
      if (_loadingSubs) const ListTile(dense: true, title: Text('جاري البحث عن ترجمات...')),
      if (!_loadingSubs && !hasMain)
        const ListTile(dense: true, title: Text('ما لقيت ترجمة عربية أو إنجليزية')),
      if (otherCount > 0)
        ExpansionTile(
          title: Text('لغات أخرى ($otherCount)'),
          children: [
            for (final t in embOther) embTile(t),
            for (final x in g.other) extTile(x),
          ],
        ),
      ListTile(
        dense: true,
        leading: const Icon(Icons.folder_open),
        title: const Text('اختيار ملف ترجمة من الجهاز'),
        onTap: () {
          Navigator.pop(ctx);
          _pickLocalSubtitle();
        },
      ),
    ];
  }

  List<Widget> _audioTab(BuildContext ctx) {
    final cur = _player.state.track.audio;
    final tracks = _player.state.tracks.audio.where((t) => t.id != 'no').toList();
    final real = tracks.where((t) => t.id != 'auto').length;
    return [
      if (real <= 1) const ListTile(dense: true, title: Text('فيه مسار صوت واحد فقط')),
      for (final t in tracks)
        _subTile(
          _label(t.id, t.title, t.language),
          selected: t == cur,
          onTap: () {
            _player.setAudioTrack(t);
            Navigator.pop(ctx);
          },
        ),
    ];
  }

  List<Widget> _adjustTab(BuildContext ctx, void Function(VoidCallback) setD) => [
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
        _section('مظهر الترجمة'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Wrap(
            spacing: 8,
            children: [
              for (var i = 0; i < _subColors.length; i++)
                ChoiceChip(
                  avatar: CircleAvatar(backgroundColor: _subColors[i], radius: 8),
                  label: Text(_subColorNames[i]),
                  selected: _subColorIdx == i,
                  onSelected: (_) {
                    setD(() => _subColorIdx = i);
                    _set(() {});
                    SettingsStore.setSubColor(i);
                  },
                ),
            ],
          ),
        ),
        ListTile(
          dense: true,
          leading: const Icon(Icons.format_color_fill),
          title: Text(_subBgNames[_subBg]),
          subtitle: const Text('اضغط للتغيير'),
          onTap: () {
            final n = (_subBg + 1) % 3;
            setD(() => _subBg = n);
            _set(() {});
            SettingsStore.setSubBg(n);
          },
        ),
        SwitchListTile(
          dense: true,
          title: const Text('حدود حول الحروف'),
          value: _subOutline,
          onChanged: (v) {
            setD(() => _subOutline = v);
            _set(() {});
            SettingsStore.setSubOutline(v);
          },
        ),
        SwitchListTile(
          dense: true,
          title: const Text('خط عريض'),
          value: _subBold,
          onChanged: (v) {
            setD(() => _subBold = v);
            _set(() {});
            SettingsStore.setSubBold(v);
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
      ];

  Future<void> _showTracks() async {
    final h = MediaQuery.of(context).size.height;
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: L10n.dir,
        child: StatefulBuilder(
          builder: (ctx, setD) => Dialog(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 520, maxHeight: h * 0.9),
              child: DefaultTabController(
                length: 3,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const TabBar(tabs: [Tab(child: Text('الترجمة')), Tab(child: Text('الصوت')), Tab(child: Text('ضبط'))]),
                    Flexible(
                      child: SizedBox(
                        height: h * 0.9 - 56,
                        child: TabBarView(children: [
                          ListView(children: _subtitleTab(ctx)),
                          ListView(children: _audioTab(ctx)),
                          ListView(children: _adjustTab(ctx, setD)),
                        ]),
                      ),
                    ),
                  ],
                ),
              ),
            ),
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

  /// إذا دخلنا مشهد مفعّل: نقفز لنهايته
  void _checkSkip(Duration pos) {
    if (!SettingsStore.skipOn || _skips.isEmpty || _resumeTarget != null) return;
    final now = DateTime.now();
    if (now.difference(_lastSkip) < const Duration(milliseconds: 800)) return;
    final cats = SettingsStore.skipCats;
    final ms = pos.inMilliseconds;
    for (final r in _skips) {
      if (ms >= r.startMs && ms < r.endMs && (r.category == 'manual' || cats.contains(r.category))) {
        _lastSkip = now;
        _player.seek(Duration(milliseconds: r.endMs));
        _toast('تم تخطي مشهد', seconds: 1);
        return;
      }
    }
  }

  Future<void> _saveSkips() async {
    _skips.sort((a, b) => a.startMs.compareTo(b.startMs));
    await SkipStore.save(widget.videoId, _skips);
  }

  /// فحص تلقائي: نستبدل المشاهد التلقائية القديمة بالجديدة ونبقي اليدوية والمستوردة
  bool _scanStartedHere = false;
  Future<void> _autoScan() async {
    if (AutoScan.running) {
      _toast('فحص آخر جارٍ بالخلفية، انتظر لين يخلص');
      return;
    }
    _scanStartedHere = true;
    _player.pause();
    _scanProg.value = 0;
    _toast('بدأ الفحص — قد ياخذ عدة دقائق');
    try {
      final found = await AutoScan.run(
        url: widget.url,
        onProgress: (p) => _scanProg.value = p,
      );
      if (!mounted) return;
      _skips = [..._skips.where((r) => r.severity != 'auto'), ...found];
      await _saveSkips();
      _toast(found.isEmpty ? 'انتهى الفحص: ما لقيت مشاهد' : 'انتهى الفحص: ${found.length} مشهد');
    } catch (e) {
      _toast('تعذر الفحص: $e');
    } finally {
      _scanStartedHere = false;
      _scanProg.value = null;
    }
  }

  Future<void> _importMcf() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    final f = res?.files.single;
    final bytes = f?.bytes;
    if (bytes == null) return;
    final found = SkipStore.parseMcf(utf8.decode(bytes, allowMalformed: true).replaceFirst('\uFEFF', ''));
    if (found.isEmpty) {
      _toast('ما لقيت مشاهد بالملف');
      return;
    }
    _skips = [..._skips.where((r) => r.category == 'manual'), ...found];
    await _saveSkips();
    _toast('تمت إضافة ${found.length} مشهد');
  }

  /// رسالة بأعلى الشاشة (حتى ما تتداخل مع رسائل الترجمة اللي تظهر تحت)
  String? _note;
  Timer? _noteTimer;
  void _toast(String t, {int seconds = 3}) {
    _noteTimer?.cancel();
    _set(() => _note = t);
    _noteTimer = Timer(Duration(seconds: seconds), () => _set(() => _note = null));
  }

  String _mmss(int ms) => _fmt(Duration(milliseconds: ms));

  Future<void> _showSkipDialog() async {
    final h = MediaQuery.of(context).size.height;
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: L10n.dir,
        child: StatefulBuilder(
          builder: (ctx, setD) {
            final cats = SettingsStore.skipCats;
            return Dialog(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 520, maxHeight: h * 0.9),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    SwitchListTile(
                      title: const Text('تخطي المشاهد'),
                      value: SettingsStore.skipOn,
                      onChanged: (v) async {
                        await SettingsStore.setSkipOn(v);
                        setD(() {});
                      },
                    ),
                    SwitchListTile(
                      title: const Text('فحص تلقائي بعد اكتمال التنزيل'),
                      subtitle: const Text('يشتغل بالخلفية والتطبيق مفتوح'),
                      value: SettingsStore.autoScanAfterDownload,
                      onChanged: (v) async {
                        await SettingsStore.setAutoScanAfterDownload(v);
                        setD(() {});
                      },
                    ),
                    _section('التصنيفات اللي تنتخطى'),
                    ...skipCategoryNames.entries.map((e) => CheckboxListTile(
                          dense: true,
                          title: Text(e.value),
                          value: cats.contains(e.key),
                          onChanged: (v) async {
                            final n = [...cats];
                            v == true ? n.add(e.key) : n.remove(e.key);
                            await SettingsStore.setSkipCats(n);
                            setD(() {});
                          },
                        )),
                    _section('تحديد مشهد بنفسك'),
                    ListTile(
                      leading: Icon(_markStart == null ? Icons.flag_outlined : Icons.flag),
                      title: Text(_markStart == null
                          ? 'ابدأ تحديد مشهد من هنا (${_fmt(_pos)})'
                          : 'انتهى المشهد هنا (${_fmt(_pos)}) — البداية ${_fmt(_markStart!)}'),
                      onTap: () async {
                        if (_markStart == null) {
                          _markStart = _pos;
                        } else {
                          final s = _markStart!.inMilliseconds, e = _pos.inMilliseconds;
                          _markStart = null;
                          if (e > s + 500) {
                            _skips.add(SkipRange(s, e, 'manual'));
                            await _saveSkips();
                          }
                        }
                        setD(() {});
                      },
                    ),
                    ValueListenableBuilder<double?>(
                      valueListenable: _scanProg,
                      builder: (_, p, __) => p == null
                          ? ListTile(
                              leading: const Icon(Icons.auto_awesome),
                              title: const Text('فحص تلقائي بالذكاء الاصطناعي'),
                              subtitle: const Text('يكشف الجنس والعري فقط • أفضل بعد التنزيل'),
                              onTap: _autoScan,
                            )
                          : ListTile(
                              leading: const Icon(Icons.auto_awesome),
                              title: Text('جاري الفحص ${(p * 100).round()}%'),
                              subtitle: LinearProgressIndicator(value: p),
                              trailing: IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: AutoScan.cancel,
                              ),
                            ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.file_open),
                      title: const Text('استيراد ملف مشاهد (.mcf)'),
                      onTap: () async {
                        await _importMcf();
                        setD(() {});
                      },
                    ),
                    if (_skips.isNotEmpty) _section('المشاهد المحفوظة (${_skips.length})'),
                    ..._skips.map((r) => ListTile(
                          dense: true,
                          title: Text('${_mmss(r.startMs)}  →  ${_mmss(r.endMs)}'),
                          subtitle: Text(r.severity == 'auto' ? 'تلقائي' : r.category == 'manual' ? 'يدوي' : (skipCategoryNames[r.category] ?? r.category)),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              _skips.remove(r);
                              await _saveSkips();
                              setD(() {});
                            },
                          ),
                          onTap: () => _player.seek(Duration(milliseconds: (r.startMs - 3000).clamp(0, r.startMs).toInt())),
                        )),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    _focus.requestFocus();
  }

  // ───────────── سرعة التشغيل ─────────────

  String _rateLabel(double r) => r == 1.0 ? 'عادية' : '${r}x';

  void _setRate(double r) {
    _player.setRate(r);
    _set(() => _rate = r);
    _toast('السرعة: ${_rateLabel(r)}', seconds: 1);
  }

  Future<void> _showSpeed() async {
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: L10n.dir,
        child: SimpleDialog(
          title: const Text('سرعة التشغيل'),
          children: [
            for (final r in _rates)
              _subTile(_rateLabel(r), selected: _rate == r, onTap: () {
                Navigator.pop(ctx);
                _setRate(r);
              }),
          ],
        ),
      ),
    );
    _focus.requestFocus(); // نرجّع الريموت للمشغّل
  }

  // ───────────── الإيماءات ─────────────
  // نقرتان: يمين/يسار الشاشة = ±10 ث، الوسط = تشغيل/إيقاف
  // سحب عمودي: النصف الأيمن = الصوت، النصف الأيسر = السطوع

  void _onDoubleTap() {
    final w = MediaQuery.of(context).size.width;
    final x = _tapPos.dx;
    if (x < w * 0.4) {
      _seekBy(-10, showControls: false);
      _toast('−10 ث', seconds: 1);
    } else if (x > w * 0.6) {
      _seekBy(10, showControls: false);
      _toast('+10 ث', seconds: 1);
    } else {
      _player.playOrPause();
    }
  }

  void _onDragStart(DragStartDetails d) {
    _dragVolume = d.globalPosition.dx > MediaQuery.of(context).size.width / 2;
  }

  void _onDragUpdate(DragUpdateDetails d) {
    final h = MediaQuery.of(context).size.height;
    final delta = -d.delta.dy / (h * 0.6); // سحب 60% من الارتفاع = المدى كاملاً
    if (_dragVolume) {
      _volume = (_volume + delta * 100).clamp(0.0, 100.0);
      _player.setVolume(_volume);
      _toast('الصوت: ${_volume.round()}%', seconds: 1);
    } else {
      final dim = (_dim - delta * 0.8).clamp(0.0, 0.8);
      _set(() => _dim = dim);
      _toast('السطوع: ${((1 - dim / 0.8) * 100).round()}%', seconds: 1);
    }
  }

  // ───────────── الحلقة التالية ─────────────

  /// معرّف الحلقة التالية (للمسلسلات فقط، الصيغة tt123:الموسم:الحلقة)
  String? get _nextVideoId {
    if (widget.type != 'series') return null;
    final p = widget.videoId.split(':');
    if (p.length != 3) return null;
    final se = int.tryParse(p[1]), ep = int.tryParse(p[2]);
    if (se == null || ep == null) return null;
    return '${p[0]}:$se:${ep + 1}';
  }

  String get _nextTitle {
    final re = RegExp(r'S(\d+)E(\d+)\s*$');
    if (!re.hasMatch(widget.title)) return '${widget.title} • الحلقة التالية';
    return widget.title.replaceFirstMapped(re, (m) => 'S${m[1]}E${int.parse(m[2]!) + 1}');
  }

  /// نعرض الاقتراح بآخر 40 ثانية من الحلقة (للمقاطع الأطول من 5 دقائق فقط)
  bool get _showNext =>
      _nextVideoId != null &&
      !_nextDismissed &&
      _dur.inSeconds > 300 &&
      _pos > Duration.zero &&
      (_dur - _pos).inSeconds <= 40;

  /// يفتح مصادر الحلقة التالية مكان المشغّل (المصدر يختاره المستخدم كالعادة).
  /// الحفظ وإرسال المشاهدة لـ Trakt يصيران بـ dispose عند الاستبدال.
  void _openNext() {
    final id = _nextVideoId;
    if (id == null) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => StreamsScreen(
          title: _nextTitle,
          type: widget.type,
          videoId: id,
          poster: widget.poster,
        ),
      ),
    );
  }

  Widget _nextCard() => Material(
        color: const Color(0xE6000000),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Directionality(
            textDirection: L10n.dir,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: tr('إخفاء'),
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => setState(() => _nextDismissed = true),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('الحلقة التالية', style: TextStyle(fontSize: 12, color: Colors.white70)),
                  Text(_nextTitle, style: const TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: _openNext,
                icon: const Icon(Icons.skip_next),
                label: const Text('المصادر'),
              ),
            ]),
          ),
        ),
      );

  void _cycleFit() {
    final next = (_fitMode + 1) % _fits.length;
    SettingsStore.setVideoFit(next);
    _set(() => _fitMode = next);
    _toast('عرض الشاشة: ${_fitNames[next]}', seconds: 1);
    _showControls();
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
            IconButton(
              tooltip: tr('عرض الشاشة: ${_fitNames[_fitMode]}'),
              icon: Icon(_fitMode == 0 ? Icons.fit_screen : (_fitMode == 1 ? Icons.crop_free : Icons.aspect_ratio)),
              onPressed: _cycleFit,
            ),
            IconButton(
              tooltip: tr('تخطي المشاهد'),
              icon: Icon(SettingsStore.skipOn ? Icons.visibility_off : Icons.visibility),
              onPressed: _showSkipDialog,
            ),
            if (_rate != 1.0)
              Text(_rateLabel(_rate), style: const TextStyle(fontWeight: FontWeight.bold)),
            IconButton(tooltip: tr('سرعة التشغيل'), icon: const Icon(Icons.speed), onPressed: _showSpeed),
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
    _resumeTimer?.cancel();
    _noteTimer?.cancel();
    ScanQueue.playersOpen--;
    if (_scanStartedHere) AutoScan.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _save();
    if (_dur.inSeconds >= 60) {
      // Trakt: 80%+ تُسجّل مشاهَدة، وأقل تنحفظ كتقدّم موقوف
      _scrobble?.stop(_player.state.position.inMilliseconds * 100 / _dur.inMilliseconds);
    }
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
            onDoubleTapDown: (d) => _tapPos = d.globalPosition,
            onDoubleTap: _onDoubleTap,
            onVerticalDragStart: _onDragStart,
            onVerticalDragUpdate: _onDragUpdate,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // اتجاه RTL هنا فقط حتى تنعرض الترجمة العربية بعلامات الترقيم الصحيحة
                Directionality(
                  textDirection: L10n.dir,
                  child: Video(
                    controller: _video,
                    fit: _fits[_fitMode],
                    controls: NoVideoControls,
                    subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
                  ),
                ),
                if (_dim > 0) IgnorePointer(child: ColoredBox(color: Colors.black.withOpacity(_dim))),
                _subtitleLayer(),
                if (_note != null)
                  Positioned(
                    top: 24,
                    left: 24,
                    right: 24,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xCC000000),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Directionality(
                            textDirection: L10n.dir,
                            child: Text(_note!, style: const TextStyle(fontSize: 15)),
                          ),
                        ),
                      ),
                    ),
                  ),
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
                if (_showNext) Positioned(right: 24, bottom: 130, child: _nextCard()),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
