import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../core/account.dart';
import '../core/addon_store.dart';
import '../core/settings_store.dart';
import '../core/updater.dart';
import '../widgets/update_dialog.dart';
import '../core/trakt.dart';
import '../core/trakt_sync.dart';
import 'addons_screen.dart';
import 'trakt_screen.dart';

/// الإعدادات: الحساب (اسم وصورة محلية)، الإضافات، التحديثات
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  void initState() {
    super.initState();
    // إذا مربوط مع Trakt: نحدّث الاسم والصورة بهدوء
    if (Trakt.loggedIn) {
      TraktSync.syncProfile().then((_) {
        if (mounted) setState(() {});
      }).catchError((_) {});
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

  @override
  Widget build(BuildContext context) {
    final name = Account.name;
    final avatar = _avatar();
    final fromTrakt = Account.fromTrakt;
    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
        children: [
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              leading: CircleAvatar(
                radius: 28,
                backgroundColor: Colors.grey.shade800,
                backgroundImage: avatar,
                child: avatar == null ? const Icon(Icons.person, size: 30) : null,
              ),
              title: Text(name.isEmpty ? 'إنشاء حساب' : name, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(fromTrakt
                  ? 'من حساب Trakt${TraktStore.username.isEmpty ? '' : ' • @${TraktStore.username}'}'
                  : (name.isEmpty ? 'أضف اسمك وصورتك' : 'اضغط للتعديل')),
              trailing: Icon(fromTrakt
                  ? Icons.link
                  : (name.isEmpty ? Icons.add_circle_outline : Icons.edit_outlined)),
              onTap: fromTrakt
                  ? () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => const TraktScreen()));
                      if (mounted) setState(() {});
                    }
                  : _editProfile,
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
              leading: const Icon(Icons.sync_alt),
              title: const Text('Trakt'),
              subtitle: Text(Trakt.loggedIn
                  ? 'مربوط${TraktStore.username.isEmpty ? '' : ' • ${TraktStore.username}'}'
                  : 'اربط حسابك لمزامنة قائمتي وقوائمك وما شاهدته'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const TraktScreen()));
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
