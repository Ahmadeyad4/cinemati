import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../core/account.dart';
import '../core/episode_alerts.dart';
import '../core/addon_store.dart';
import '../core/settings_store.dart';
import '../core/updater.dart';
import '../widgets/update_dialog.dart';
import '../core/trakt.dart';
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

  ImageProvider? _avatar() => Account.avatar;

  Future<String?> _pickPhoto() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image);
    final src = res?.files.single.path;
    if (src == null) return null;
    final docs = await getApplicationDocumentsDirectory();
    final m = RegExp(r'\.([A-Za-z0-9]{2,4})$').firstMatch(src);
    final dst = '${docs.path}/profile_${DateTime.now().millisecondsSinceEpoch}.${m?.group(1) ?? 'jpg'}';
    await File(src).copy(dst);
    return dst;
  }

  Future<void> _editProfile() async {
    final name = TextEditingController(text: SettingsStore.profileName);
    var photo = SettingsStore.profilePhoto;
    final oldPhoto = photo;
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(SettingsStore.profileName.isEmpty ? 'إنشاء حساب' : 'تعديل الحساب'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                GestureDetector(
                  onTap: () async {
                    final p = await _pickPhoto();
                    if (p != null) set(() => photo = p);
                  },
                  child: CircleAvatar(
                    radius: 44,
                    backgroundColor: Colors.grey.shade800,
                    backgroundImage: photo.isNotEmpty && File(photo).existsSync() ? FileImage(File(photo)) : null,
                    child: photo.isEmpty ? const Icon(Icons.add_a_photo, size: 30) : null,
                  ),
                ),
                if (photo.isNotEmpty)
                  TextButton(onPressed: () => set(() => photo = ''), child: const Text('إزالة الصورة')),
                const SizedBox(height: 12),
                TextField(
                  controller: name,
                  maxLength: 30,
                  decoration: const InputDecoration(labelText: 'الاسم', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 4),
                const Text(
                  'الحساب محفوظ على هذا الجهاز فقط.',
                  style: TextStyle(fontSize: 12, color: Colors.white54),
                ),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('حفظ')),
            ],
          ),
        ),
      ),
    );
    final newName = name.text.trim();
    name.dispose();
    if (saved == true) {
      await SettingsStore.setProfileName(newName);
      await SettingsStore.setProfilePhoto(photo);
    }
    // ننظف الصور اللي ما عادت مستخدمة
    final keep = saved == true ? photo : oldPhoto;
    for (final p in {oldPhoto, photo}) {
      if (p.isNotEmpty && p != keep) {
        try {
          await File(p).delete();
        } catch (_) {}
      }
    }
    if (mounted) setState(() {});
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

  Future<void> _openTrakt() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TraktScreen()));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final name = Account.name;
    final avatar = _avatar();
    final fromTrakt = Account.fromTrakt;
    final user = TraktStore.username;
    return Scaffold(
      appBar: AppBar(title: const Text('حسابي')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          Column(
            children: [
              CircleAvatar(
                radius: 48,
                backgroundColor: Colors.grey.shade800,
                backgroundImage: avatar,
                child: avatar == null ? const Icon(Icons.person, size: 48) : null,
              ),
              const SizedBox(height: 12),
              Text(
                name.isEmpty ? 'مرحباً' : name,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              if (fromTrakt && user.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text('@$user', style: const TextStyle(color: Colors.white54)),
                ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: Icon(fromTrakt ? Icons.link : Icons.edit_outlined, size: 18),
                label: Text(fromTrakt ? 'حساب Trakt' : (name.isEmpty ? 'إنشاء حساب' : 'تعديل الحساب')),
                onPressed: fromTrakt ? _openTrakt : _editProfile,
              ),
            ],
          ),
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
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.sync_alt),
              title: const Text('Trakt'),
              subtitle: Text(Trakt.loggedIn
                  ? 'مربوط${user.isEmpty ? '' : ' • $user'}'
                  : 'اربط حسابك لمزامنة قائمتي وقوائمك وما شاهدته'),
              trailing: const Icon(Icons.chevron_left),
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
              trailing: const Icon(Icons.chevron_left),
              onTap: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const AddonsScreen()));
                if (mounted) setState(() {});
              },
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.system_update),
              title: const Text('التحديثات'),
              subtitle: Text('النسخة الحالية: ${Updater.appVersion}\nالتحميل يدعم الإيقاف المؤقت والاستمرار'),
              isThreeLine: true,
              trailing: const Icon(Icons.chevron_left),
              onTap: () => checkForUpdate(context, manual: true),
            ),
          ),
        ],
      ),
    );
  }
}
