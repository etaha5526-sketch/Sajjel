import 'package:centers_app/app/public_router.dart';
import 'package:centers_app/core/security/lock_store.dart';
import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/presentation/auth_routes.dart';
import 'package:centers_app/features/billing/presentation/billing_providers.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_admin_repository.dart';
import '../../support/fake_auth_repository.dart';
import '../../support/pump_app.dart';

/// The accessibility audit (CLAUDE.md §11): on the main pages of every role,
/// targets are at least 48dp, every button has a name for screen readers, and
/// text has enough contrast.
void main() {
  Future<void> audit(WidgetTester tester, String page) async {
    for (final rule in [
      androidTapTargetGuideline,
      labeledTapTargetGuideline,
      textContrastGuideline,
    ]) {
      final result = await rule.evaluate(tester);
      expect(result.passed, isTrue, reason: '$page: ${result.reason}');
    }
  }

  Future<void> visit(
    WidgetTester tester,
    Provider<GoRouter> router,
    List<String> pages,
  ) async {
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    for (final page in pages) {
      container.read(router).go(page);
      await tester.pumpAndSettle();
      await audit(tester, page);
      // The parts below the fold too.
      final list = find.byType(Scrollable).hitTestable();
      if (list.evaluate().isNotEmpty) {
        await tester.drag(list.first, const Offset(0, -500));
        await tester.pumpAndSettle();
        await audit(tester, '$page, further down');
      }
    }
  }

  Future<void> tabs(WidgetTester tester, String who) async {
    await audit(tester, '$who home');
    final bar = find.byType(NavigationBar);
    if (bar.evaluate().isEmpty) return;
    final count = tester.widget<NavigationBar>(bar).destinations.length;
    for (var i = 1; i < count; i++) {
      await tester.tap(find.byType(NavigationDestination).at(i));
      await tester.pumpAndSettle();
      await audit(tester, '$who tab $i');
    }
  }

  testWidgets('signed out', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(tester, FakeAuthRepository(), publicRouterProvider);
    await visit(tester, publicRouterProvider, [
      ...AuthRoutes.signedOutOnly,
      ...AuthRoutes.open,
    ]);
    semantics.dispose();
  });

  for (final (role, pages) in [
    (AppRole.student, [AuthRoutes.deleteAccount, PaymentRoutes.mine]),
    (AppRole.teacher, [AuthRoutes.changePassword]),
    (
      AppRole.centerOwner,
      [
        CenterRoutes.settings,
        CenterRoutes.staff,
        CenterRoutes.subjects,
        CenterRoutes.packages,
        CenterRoutes.teachers,
        CenterRoutes.export,
        StudentRoutes.list,
        PaymentRoutes.receipts,
        BillingRoutes.home,
        CashRoutes.box,
      ],
    ),
  ]) {
    testWidgets(role.name, (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(
        tester,
        FakeAuthRepository(signedIn(role)),
        publicRouterProvider,
      );
      await tabs(tester, role.name);
      await visit(tester, publicRouterProvider, pages);
      semantics.dispose();
    });
  }

  testWidgets('admin', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(
      tester,
      FakeAuthRepository(signedIn(AppRole.platformAdmin, aal2: true)),
      adminRouterProvider,
      overrides: [
        adminRepositoryProvider.overrideWithValue(FakeAdminRepository()),
        initialLockRecordProvider.overrideWithValue(
          LockRecord(
            userId: 'u-1',
            lastActive: DateTime.now(),
            biometric: false,
          ),
        ),
      ],
    );
    await tabs(tester, 'admin');
    await visit(tester, adminRouterProvider, [
      AdminRoutes.centers,
      AdminRoutes.center('c0'),
      AdminRoutes.billing,
      AdminRoutes.plans,
      AdminRoutes.audit,
      AdminRoutes.deletions,
    ]);
    semantics.dispose();
  });
}
