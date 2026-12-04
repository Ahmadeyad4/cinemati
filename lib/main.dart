import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'core/addon_store.dart';
import 'core/download_manager.dart';
import 'core/progress_store.dart';
import 'core/settings_store.dart';
import 'screens/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await AddonStore.init(); // يهيّئ Hive
  await ProgressStore.init();
  await SettingsStore.init();
  await DownloadManager.instance.init();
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
