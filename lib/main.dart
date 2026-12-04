import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'core/addon_store.dart';
import 'core/download_manager.dart';
import 'core/progress_store.dart';
import 'core/settings_store.dart';
import 'screens/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    MediaKit.ensureInitialized();
    await AddonStore.init(); // يهيّئ Hive
    await ProgressStore.init();
    await SettingsStore.init();
    await DownloadManager.instance.init();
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
}

class CinematiApp extends StatelessWidget {
  const CinematiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'سينماتي',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0B10),
      ),
      builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
      home: const HomeScreen(),
    );
  }
}
