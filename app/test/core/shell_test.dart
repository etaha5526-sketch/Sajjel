import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/theme/app_theme.dart';
import 'package:centers_app/core/widgets/app_shell.dart';
import 'package:centers_app/core/widgets/hub.dart';
import 'package:centers_app/core/widgets/motion.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  AppTab tab(String id) => (
    id: id,
    icon: Icons.home_outlined,
    selected: Icons.home,
    label: id,
    page: Text('page $id'),
  );

  testWidgets('only the page in view is built', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: AppShell(tabs: [tab('one'), tab('two')])),
    );
    expect(find.text('page one'), findsOneWidget);
    expect(find.text('page two', skipOffstage: false), findsNothing);
    await tester.tap(find.text('two'));
    await tester.pumpAndSettle();
    expect(find.text('page two'), findsOneWidget);
    expect(find.text('page one', skipOffstage: false), findsNothing);
  });

  testWidgets('a page that goes away leads back to the first', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: AppShell(tabs: [tab('one'), tab('two')])),
    );
    await tester.tap(find.text('two'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(MaterialApp(home: AppShell(tabs: [tab('one')])));
    await tester.pumpAndSettle();
    expect(find.text('page one'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nothing moves when the phone asks for less motion', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Column(
          children: [
            const Entrance(index: 3, child: Text('here')),
            CountUp(120, text: (v) => '$v'),
            const Expanded(child: Skeleton()),
          ],
        ),
      ),
    );
    expect(find.text('120'), findsOneWidget);
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('groups open and close, and say what is inside', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: HubGroup(
            icon: Icons.home,
            accent: AppAccent.blue,
            title: 'group',
            items: [
              (
                icon: Icons.home,
                accent: AppAccent.blue,
                label: 'place',
                open: () => opened++,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('group'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('place').last);
    expect(opened, 1);
  });

  test('the phone bars match the page', () {
    final style = AppTheme.light().appBarTheme.systemOverlayStyle!;
    expect(style.statusBarColor, Colors.transparent);
    expect(style.systemNavigationBarColor, isNot(Colors.black));
    expect(style.systemNavigationBarIconBrightness, Brightness.dark);
  });
}
