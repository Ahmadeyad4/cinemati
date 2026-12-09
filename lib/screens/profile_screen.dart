import 'dart:io';
import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/episode_alerts.dart';
import '../core/addon_store.dart';
import '../core/settings_store.dart';
import '../core/update_notifier.dart';
import '../core/updater.dart';
import '../widgets/update_dialog.dart';
import '../core/trakt.dart';
import '../core/trakt_dropped.dart';
import '../core/trakt_history.dart';
import '../core/trakt_progress.dart';
import '../core/trakt_sync.dart';
import '../core/watchlist_store.dart';
import 'addons_screen.dart';
import 'trakt_screen.dart';
import 'watched_screen.dart';

/// "حسابي": الصورة والاسم، إحصائيات المشاهدة، الإضافات، Trakt، التحديثات (تاب بالشريط السفلي، حلّ محل الإعدادات)
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  @override
  void initState() {
    super.initState();
    // إذا مربوط مع Trakt: نحدّث الاسم والصورة بهدوء
    if (Trakt.loggedIn) {
      TraktSync.syncProfile().then((_) {
        if (mounted) setState(() {});
      }).catchError((_) {});
      // نجدّد المشاهَد (أفلام/مسلسلات/حلقات) حتى تطلع الأعداد صحيحة بدون ما تدخل على كل مسلسل
      TraktHistory.sync().catchError((_) {});
    }
  }

  /// صورة Trakt فقط (ما عاد كو حساب محلي)
  ImageProvider? _traktAvatar() {
    final p = TraktStore.impPhotoPath;
    if (p.isEmpty) return null;
    final f = File(p);
    return f.existsSync() ? FileImage(f) : null;
  }

  Widget _stat(String value, String label, {VoidCallback? onTap}) => Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(label, style: const TextStyle(fontSize: 12, color: Colors.white60)),
              ],
            ),
          ),
        ),
      );

  void _openWatched(int tab) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => WatchedScreen(initialTab: tab)));

  Future<void> _toggleAlerts(bool v) async {
    final messenger = ScaffoldMessenger.of(context);
    await SettingsStore.setEpisodeAlerts(v);
    if (mounted) setState(() {});
    if (!v) {
      await EpisodeAlerts.disable();
      return;
    }
    final ok = await EpisodeAlerts.enable();
    if (!ok) {
      await SettingsStore.setEpisodeAlerts(false);
      if (mounted) setState(() {});
      messenger.showSnackBar(const SnackBar(content: Text('ما اشتغل: اسمح للتطبيق بالإشعارات')));
    } else {
      messenger.showSnackBar(const SnackBar(content: Text('تمام، راح أنبّهك لما تنزل حلقة جديدة')));
    }
  }

  /// اختيار لغة الواجهة: يعيد بناء التطبيق كله باللغة الجديدة
  Future<void> _pickLanguage() async {
    final code = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('اللغة / Language'),
        children: [
          for (final k in L10n.codes)
            ListTile(
              title: nativeText(L10n.names[k]!),
              trailing: k == L10n.lang ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(c, k),
            ),
        ],
      ),
    );
    if (code == null || code == L10n.lang) return;
    await UpdateNotifier.saveLang(code);
    await L10n.set(code);
  }

  Future<void> _openTrakt() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TraktScreen()));
    if (mounted) setState(() {});
  }

  Widget _header() {
    if (!Trakt.loggedIn) {
      // غير مربوط: بدل الحساب المحلي نطلب الربط مع Trakt
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              CircleAvatar(
                radius: 40,
                backgroundColor: Colors.grey.shade800,
                child: const Icon(Icons.person_outline, size: 40),
              ),
              const SizedBox(height: 12),
              Text(
                'اربط حسابك بـ Trakt',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              const Text(
                'حسابك واسمك وصورتك وما شاهدته وقوائمك كلها تجي من Trakt',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                icon: const Icon(Icons.link),
                label: const Text('ربط Trakt'),
                onPressed: _openTrakt,
              ),
            ],
          ),
        ),
      );
    }
    final user = TraktStore.username;
    final avatar = _traktAvatar();
    final name = TraktStore.impName.isNotEmpty ? TraktStore.impName : user;
    return Column(
      children: [
        CircleAvatar(
          radius: 48,
          backgroundColor: Colors.grey.shade800,
          backgroundImage: avatar,
          child: avatar == null ? const Icon(Icons.person, size: 48) : null,
        ),
        const SizedBox(height: 12),
        Text(
          name.isEmpty ? 'Trakt' : name,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
        if (user.isNotEmpty && user != name)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text('@$user', style: const TextStyle(color: Colors.white54)),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.link, size: 18),
          label: const Text('حساب Trakt'),
          onPressed: _openTrakt,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = TraktStore.username;
    return Scaffold(
      appBar: AppBar(title: const Text('حسابي')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          _header(),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: ValueListenableBuilder<int>(
                valueListenable: TraktHistory.version,
                builder: (_, __, ___) => ValueListenableBuilder<int>(
                  valueListenable: TraktProgress.version,
                  builder: (_, __, ___) => Row(
                  children: [
                    if (Trakt.loggedIn) ...[
                      _stat('${TraktHistory.watchedMoviesCount}', 'فيلم شاهدته', onTap: () => _openWatched(0)),
                      _stat('${TraktHistory.watchedShowsCount}', 'مسلسل شاهدته', onTap: () => _openWatched(1)),
                      _stat('${TraktHistory.watchedEpisodesCount}', 'حلقة شاهدتها', onTap: () => _openWatched(1)),
                    ],
                    _stat('${WatchlistStore.rawEntries().length}', 'بقائمتي'),
                  ],
                ),
                ),
              ),
            ),
          ),
          if (Trakt.loggedIn) ...[
            const SizedBox(height: 8),
            Card(
              child: ValueListenableBuilder<int>(
                valueListenable: TraktDropped.version,
                builder: (_, __, ___) => ListTile(
                  leading: const Icon(Icons.pause_circle_outline, color: Color(0xFFFFA726)),
                  title: const Text('المسلسلات الموقوفة'),
                  subtitle: Text(TraktDropped.count == 0 ? 'ما أوقفت أي مسلسل' : '${TraktDropped.count} مسلسل'),
                  trailing: Icon(chevronIcon),
                  onTap: () => _openWatched(2),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.sync_alt),
              title: const Text('Trakt'),
              subtitle: Text(Trakt.loggedIn
                  ? 'مربوط${user.isEmpty ? '' : ' • $user'}'
                  : 'اربط حسابك لمزامنة قائمتي وقوائمك وما شاهدته'),
              trailing: Icon(chevronIcon),
              onTap: _openTrakt,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: SwitchListTile(
              secondary: const Icon(Icons.notifications_active_outlined),
              title: const Text('تنبيه الحلقات الجديدة'),
              subtitle: Text(Trakt.loggedIn
                  ? 'إشعار لما تنزل حلقة جديدة من مسلسلاتك على Trakt'
                  : 'يحتاج ربط حساب Trakt'),
              value: Trakt.loggedIn && SettingsStore.episodeAlerts,
              onChanged: Trakt.loggedIn ? _toggleAlerts : null,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.extension),
              title: const Text('الإضافات'),
              subtitle: Text('${AddonStore.urls.length} مثبّتة'),
              trailing: Icon(chevronIcon),
              onTap: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const AddonsScreen()));
                if (mounted) setState(() {});
              },
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.language),
              title: const Text('اللغة / Language'),
              subtitle: nativeText(L10n.names[L10n.lang]!),
              trailing: Icon(chevronIcon),
              onTap: _pickLanguage,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.system_update),
              title: const Text('التحديثات'),
              subtitle: Text('النسخة الحالية: ${Updater.appVersion}\nالتحميل يدعم الإيقاف المؤقت والاستمرار'),
              isThreeLine: true,
              trailing: Icon(chevronIcon),
              onTap: () => checkForUpdate(context, manual: true),
            ),
          ),
        ],
      ),
    );
  }
}
