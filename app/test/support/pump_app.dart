import 'package:centers_app/app/app.dart';
import 'package:centers_app/core/config/app_env.dart';
import 'package:centers_app/core/config/app_flavor.dart';
import 'package:centers_app/core/config/app_providers.dart';
import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/security/biometrics.dart';
import 'package:centers_app/core/security/lock_store.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/features/accounting/presentation/accounting_providers.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/billing/presentation/billing_providers.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/dashboards/presentation/dashboard_providers.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/guardians/presentation/message_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/students/presentation/scan_screen.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_accounting.dart';
import 'fake_attendance.dart';
import 'fake_auth_repository.dart';
import 'fake_billing.dart';
import 'fake_cash.dart';
import 'fake_center.dart';
import 'fake_dashboards.dart';
import 'fake_exams.dart';
import 'fake_messages.dart';
import 'fake_offline.dart';
import 'fake_payments.dart';
import 'fake_security.dart';
import 'fake_students.dart';

/// Pumps the real app (router, theme, l10n) with a fake auth backend.
Future<AppLocalizations> pumpApp(
  WidgetTester tester,
  FakeAuthRepository repo,
  Provider<GoRouter> router, {
  double textScale = 1,
  AppFlavor flavor = AppFlavor.public,
  LockStore? lockStore,
  PlatformSecurity? platform,
  Biometrics? biometrics,
  FakeCenter? center,
  FakeStudents? students,
  FakeAttendance? attendance,
  FakeOffline? offline,
  FakePayments? payments,
  FakeAccounting? accounting,
  FakeExams? exams,
  FakeDashboards? dashboards,
  FakeCash? cash,
  FakeMessages? messages,
  FakeBilling? billing,
  List<Override> overrides = const [],
}) async {
  final fake = center ?? FakeCenter();
  final money = payments ?? FakePayments();
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData.fromView(tester.view)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(repo),
          appFlavorProvider.overrideWithValue(flavor),
          appEnvProvider.overrideWithValue(
            const AppEnv(
              environment: AppEnvironment.dev,
              supabaseUrl: 'http://127.0.0.1:54321',
              supabasePublishableKey: 'sb_publishable_x',
              sentryDsn: '',
              turnstileSiteKey: '',
              turnstileOrigin: '',
            ),
          ),
          lockStoreProvider.overrideWithValue(lockStore ?? FakeLockStore()),
          platformSecurityProvider.overrideWithValue(
            platform ?? FakePlatformSecurity(),
          ),
          biometricsProvider.overrideWithValue(biometrics ?? FakeBiometrics()),
          // As if the app was used a moment ago, so a restored session opens.
          if (overrides.isEmpty)
            initialLockRecordProvider.overrideWithValue(
              LockRecord(
                userId: 'u-1',
                lastActive: DateTime.now(),
                biometric: false,
              ),
            ),
          centerRepositoryProvider.overrideWithValue(fake),
          catalogRepositoryProvider.overrideWithValue(fake),
          teacherRepositoryProvider.overrideWithValue(fake),
          studentRepositoryProvider.overrideWithValue(
            students ?? FakeStudents(),
          ),
          studentFilesProvider.overrideWithValue(
            (students ?? FakeStudents()).files,
          ),
          paymentRepositoryProvider.overrideWithValue(money),
          accountingRepositoryProvider.overrideWithValue(
            accounting ?? FakeAccounting(),
          ),
          cashRepositoryProvider.overrideWithValue(cash ?? FakeCash()),
          dashboardRepositoryProvider.overrideWithValue(
            dashboards ?? FakeDashboards(),
          ),
          billingRepositoryProvider.overrideWithValue(billing ?? FakeBilling()),
          messageRepositoryProvider.overrideWithValue(
            messages ?? FakeMessages(),
          ),
          examRepositoryProvider.overrideWithValue(exams ?? FakeExams()),
          receiptOutputProvider.overrideWithValue(money),
          attendanceRepositoryProvider.overrideWithValue(
            attendance ?? FakeAttendance(),
          ),
          if (offline != null)
            offlineAttendanceProvider.overrideWithValue(offline),
          if (attendance != null)
            tableExportProvider.overrideWithValue(attendance),
          if (students != null)
            scannerViewProvider.overrideWithValue(students.scanner),
          ...overrides,
        ],
        child: CentersApp(routerProvider: router),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return await AppLocalizations.delegate.load(const Locale('ar'));
}

/// Scrolls [finder] into view, then taps it (long forms exceed the screen).
Future<void> tapOn(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

/// Opens one of the main pages from the bottom bar.
Future<void> openTab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

/// Opens a group of the last main page, then one of its places.
Future<void> openMore(
  WidgetTester tester,
  AppLocalizations l10n, {
  String? group,
  String? place,
}) async {
  await openTab(tester, l10n.navMore);
  for (final text in [?group, ?place]) {
    await tapOn(tester, find.text(text));
    await tester.pumpAndSettle();
  }
}
