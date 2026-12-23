import 'package:centers_app/core/widgets/motion.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// One of the main pages, with its place in the bottom bar. `page` is a whole
/// page with its own bar.
typedef AppTab = ({
  String id,
  IconData icon,
  IconData selected,
  String label,
  Widget page,
});

/// The main pages of a signed-in user behind a bottom bar. Only the page in
/// view exists: it loads fresh when opened, as a pushed page would, and what
/// it hides from screenshots stops with it.
class AppShell extends StatefulWidget {
  const new({required this.tabs, super.key});

  /// The first one is the start: the back button returns to it.
  final List<AppTab> tabs;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  String? _id;

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    // A page the user may no longer open falls back to the first.
    final found = tabs.indexWhere((t) => t.id == _id);
    final index = found < 0 ? 0 : found;
    final page = KeyedSubtree(
      key: ValueKey(tabs[index].id),
      child: tabs[index].page,
    );
    return PopScope(
      canPop: index == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _id = tabs.first.id);
      },
      child: Scaffold(
        // The page inside makes room for the keyboard itself.
        resizeToAvoidBottomInset: false,
        body: AnimatedSwitcher(
          duration: stillMotion(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          // The old page goes at once: two pages never load side by side.
          reverseDuration: Duration.zero,
          child: page,
        ),
        bottomNavigationBar: tabs.length < 2
            ? null
            : NavigationBar(
                selectedIndex: index,
                onDestinationSelected: (i) {
                  if (i == index) return;
                  HapticFeedback.selectionClick().ignore();
                  setState(() => _id = tabs[i].id);
                },
                destinations: [
                  for (final t in tabs)
                    NavigationDestination(
                      icon: Icon(t.icon),
                      selectedIcon: Icon(t.selected),
                      label: t.label,
                    ),
                ],
              ),
      ),
    );
  }
}
