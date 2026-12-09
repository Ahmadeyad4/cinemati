import 'package:flutter/material.dart' hide Text;
import '../core/l10n_widgets.dart';
import '../core/update_manager.dart';
import 'downloads_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';

/// الهيكل الرئيسي: شريط تنقل سفلي بخمس صفحات (الإضافات وTrakt والتحديثات داخل "حسابي").
/// الصفحات تنبني عند أول زيارة فقط (حتى ما يفتح البحث الكيبورد مع بداية التطبيق).
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _homeKey = GlobalKey<HomeScreenState>();
  final _visited = <int>{0};
  int _index = 0;
  bool _homeStale = false; // زرنا "حسابي" (ممكن تغيّرت الإضافات أو وضع Trakt): نعيد تحميل الرئيسية عند الرجوع

  void _select(int i) {
    if (i == _index) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _index = i;
      _visited.add(i);
    });
    if (i == 4) _homeStale = true;
    if (i == 0 && _homeStale) {
      _homeStale = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _homeKey.currentState?.reload());
    }
  }

  Widget _tab(int i, Widget Function() build) => _visited.contains(i) ? build() : const SizedBox.shrink();

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(0);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _index,
          children: [
            HomeScreen(key: _homeKey),
            _tab(1, () => const SearchScreen()),
            _tab(2, () => const LibraryScreen()),
            _tab(3, () => const DownloadsScreen()),
            _tab(4, () => const ProfileScreen()),
          ],
        ),
        bottomNavigationBar: AnimatedBuilder(
          animation: UpdateManager.instance,
          builder: (context, _) {
            // نقطة على أيقونة التنزيلات لما التحديث جاهز للتثبيت
            final ready = UpdateManager.instance.state == UpdateState.ready;
            return NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: _select,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: [
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: tr('الرئيسية')),
            NavigationDestination(icon: Icon(Icons.search), selectedIcon: Icon(Icons.search), label: tr('بحث')),
            NavigationDestination(icon: Icon(Icons.video_library_outlined), selectedIcon: Icon(Icons.video_library), label: tr('مكتبتي')),
            NavigationDestination(
              icon: Badge(isLabelVisible: ready, child: const Icon(Icons.download_outlined)),
              selectedIcon: Badge(isLabelVisible: ready, child: const Icon(Icons.download)),
              label: tr('التنزيلات'),
            ),
            NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: tr('حسابي')),
          ],
            );
          },
        ),
      ),
    );
  }
}
