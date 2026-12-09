import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart' hide Text;
import 'core/l10n_widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'core/addon.dart';
import 'core/addon_store.dart';
import 'core/download_manager.dart';
import 'core/episode_alerts.dart';
import 'core/progress_store.dart';
import 'core/skip_store.dart';
import 'core/tmdb_cache.dart';
import 'core/trakt.dart';
import 'core/trakt_history.dart';
import 'core/trakt_sync.dart';
import 'core/watchlist_store.dart';
import 'core/settings_store.dart';
import 'core/update_manager.dart';
import 'core/update_notifier.dart';
import 'core/updater.dart';
import 'widgets/update_dialog.dart';
import 'screens/shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    MediaKit.ensureInitialized();
    await AddonStore.init(); // يهيّئ Hive
    await ProgressStore.init();
    await SkipStore.init();
    await WatchlistStore.init();
    await SettingsStore.init();
    L10n.init(); // لغة الواجهة المحفوظة
    await TmdbCache.init();
    await TraktStore.init();
    await DownloadManager.instance.init();
    await UpdateManager.instance.init(); // يسترجع تحديث كان نازل أو جاهز للتثبيت
  } catch (e, st) {
    // بدل ما يسكّر التطبيق، نعرض سبب الخطأ على الشاشة
    runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SelectableText('خطأ بالتشغيل:\n$e\n\n$st', textDirection: TextDirection.ltr),
          ),
        ),
      ),
    ));
    return;
  }
  runApp(const CinematiApp());
  UpdateNotifier.setup(); // إشعار "اكو تحديث" حتى والتطبيق مسكّر
  // مزامنة هادئة بالخلفية إذا مسجّل دخول Trakt
  if (Trakt.loggedIn) {
    Future.delayed(const Duration(seconds: 3), () => TraktSync.syncWatchlist().catchError((_) => ''));
  }
  // تجديد جدولة تنبيهات الحلقات الجديدة (إذا مفعّلة)
  if (Trakt.loggedIn && SettingsStore.episodeAlerts) {
    Future.delayed(const Duration(seconds: 8), () => EpisodeAlerts.sync());
  }
}

class CinematiApp extends StatefulWidget {
  const CinematiApp({super.key});

  @override
  State<CinematiApp> createState() => _CinematiAppState();
}

class _CinematiAppState extends State<CinematiApp> with WidgetsBindingObserver {
  int _lastResumeSync = DateTime.now().millisecondsSinceEpoch;
  // تتجدد مع كل تغيير لغة حتى ما يُعاد استخدام Navigator القديم (فيبنى التطبيق من جديد بلغته الجديدة)
  var _navKey = GlobalKey<NavigatorState>();
  var _msgKey = GlobalKey<ScaffoldMessengerState>();
  String _builtLang = L10n.lang;
  StreamSubscription<Uri>? _sub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // يستقبل روابط stremio:// (وأيضاً الرابط الذي فتح التطبيق من البداية)
    _sub = AppLinks().uriLinkStream.listen(_onLink, onError: (_) {});
    // لما يخلص تنزيل التحديث: تنبيه صغير بأي صفحة، والضغط عليه يفتح التثبيت
    UpdateManager.onReady = (info) {
      _msgKey.currentState?.showSnackBar(SnackBar(
        content: Text('تحديث ${info.version} جاهز للتثبيت'),
        duration: const Duration(seconds: 10),
        action: SnackBarAction(
          label: tr('تثبيت'),
          onPressed: () async {
            final err = await UpdateManager.instance.install();
            if (err != null) _msgKey.currentState?.showSnackBar(SnackBar(content: Text(err)));
          },
        ),
      ));
    };
    // فحص التحديث بعد ما يفتح التطبيق بثواني (مرة كل 3 ساعات بالكثير)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(seconds: 4), _autoUpdate);
    });
  }

  Future<void> _autoUpdate() async {
    if (Updater.isDevBuild || !Updater.configured) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    // لو فتح التطبيق من إشعار التحديث نتجاوز مهلة الـ 3 ساعات ونعرض النافذة
    final fromNotification = await UpdateNotifier.takePending();
    if (!fromNotification && now - SettingsStore.lastUpdateCheck < 3 * 3600 * 1000) return;
    await SettingsStore.setLastUpdateCheck(now);
    final ctx = _navKey.currentContext;
    if (ctx == null) return;
    await checkForUpdate(ctx);
  }

  /// رجعت للتطبيق (مثلاً بعد ما علّمت حلقات بتطبيق Trakt الرسمي): مزامنة المشاهَد، مرة كل دقيقتين بالكثير
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !Trakt.loggedIn) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastResumeSync < 2 * 60 * 1000) return;
    _lastResumeSync = now;
    TraktHistory.sync().catchError((_) {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    UpdateManager.onReady = null;
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _onLink(Uri uri) async {
    final raw = uri.toString();
    if (uri.scheme != 'stremio' && !raw.endsWith('manifest.json')) return;
    try {
      final m = await AddonClient.fetchManifest(raw);
      final ctx = _navKey.currentContext;
      if (ctx == null) return;
      final ok = await showDialog<bool>(
        context: ctx,
        builder: (c) => Directionality(
          textDirection: L10n.dir,
          child: AlertDialog(
            title: Text('تثبيت ${m.name}؟'),
            content: Text(m.description ?? m.manifestUrl, maxLines: 6, overflow: TextOverflow.ellipsis),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('تثبيت')),
            ],
          ),
        ),
      );
      if (ok != true) return;
      await AddonStore.add(AddonClient.normalize(raw), name: m.name);
      _msgKey.currentState?.showSnackBar(SnackBar(content: Text('تمت إضافة ${m.name}')));
    } catch (e) {
      _msgKey.currentState?.showSnackBar(SnackBar(content: Text('تعذّر تثبيت الإضافة: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    // تغيير اللغة يعيد بناء التطبيق كله (المفتاح = اللغة) فتتبدل كل النصوص والاتجاه
    return ValueListenableBuilder<String>(
      valueListenable: L10n.notifier,
      builder: (context, lang, _) {
        if (lang != _builtLang) {
          _builtLang = lang;
          _navKey = GlobalKey<NavigatorState>();
          _msgKey = GlobalKey<ScaffoldMessengerState>();
        }
        return MaterialApp(
          key: ValueKey(lang),
          title: tr('سينماتي'),
          navigatorKey: _navKey,
          scaffoldMessengerKey: _msgKey,
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark(useMaterial3: true).copyWith(
            scaffoldBackgroundColor: const Color(0xFF0B0B10),
          ),
          builder: (context, child) => Directionality(textDirection: L10n.dir, child: child!),
          home: const AppShell(),
        );
      },
    );
  }
}
