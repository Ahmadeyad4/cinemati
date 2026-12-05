import 'package:flutter/material.dart';
import 'addons_screen.dart';
import 'downloads_screen.dart';
import 'home_screen.dart';
import 'search_screen.dart';

/// الهيكل الرئيسي: شريط تنقل سفلي بأربع صفحات.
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
  bool _addonsTouched = false;

  void _select(int i) {
    if (i == _index) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (i == 3) _addonsTouched = true;
    // رجعنا للرئيسية بعد ما فتحنا صفحة الإضافات: نعيد تحميل الصفوف
    if (i == 0 && _addonsTouched) {
      _addonsTouched = false;
      _homeKey.currentState?.reload();
    }
    setState(() {
      _index = i;
      _visited.add(i);
    });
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
            _tab(2, () => const DownloadsScreen()),
            _tab(3, () => const AddonsScreen()),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: _select,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: const [
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'الرئيسية'),
            NavigationDestination(icon: Icon(Icons.search), selectedIcon: Icon(Icons.search), label: 'بحث'),
            NavigationDestination(icon: Icon(Icons.download_outlined), selectedIcon: Icon(Icons.download), label: 'التنزيلات'),
            NavigationDestination(icon: Icon(Icons.extension_outlined), selectedIcon: Icon(Icons.extension), label: 'الإضافات'),
          ],
        ),
      ),
    );
  }
}
