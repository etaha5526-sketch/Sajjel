import 'package:centers_app/features/accounting/presentation/accounting_providers.dart';
import 'package:centers_app/features/accounting/presentation/accounts_screens.dart';
import 'package:centers_app/features/accounting/presentation/teacher_report_screen.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/attendance/presentation/attendance_scan_screen.dart';
import 'package:centers_app/features/attendance/presentation/report_screen.dart';
import 'package:centers_app/features/attendance/presentation/session_screen.dart';
import 'package:centers_app/features/attendance/presentation/sessions_screen.dart';
import 'package:centers_app/features/attendance/presentation/student_month_screen.dart';
import 'package:centers_app/features/attendance/presentation/unsent_screen.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:centers_app/features/auth/presentation/auth_routes.dart';
import 'package:centers_app/features/auth/presentation/screens/change_password_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/delete_account_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/legal_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/student_activate_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/student_login_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/teacher_signup_screen.dart';
import 'package:centers_app/features/auth/presentation/screens/username_login_screen.dart';
import 'package:centers_app/features/billing/presentation/billing_providers.dart';
import 'package:centers_app/features/billing/presentation/billing_screens.dart';
import 'package:centers_app/features/cashbox/presentation/cash_lists.dart';
import 'package:centers_app/features/cashbox/presentation/cash_providers.dart';
import 'package:centers_app/features/cashbox/presentation/cash_report_screen.dart';
import 'package:centers_app/features/cashbox/presentation/cashbox_screen.dart';
import 'package:centers_app/features/cashbox/presentation/close_day_screen.dart';
import 'package:centers_app/features/catalog/presentation/packages_screen.dart';
import 'package:centers_app/features/catalog/presentation/subject_screen.dart';
import 'package:centers_app/features/catalog/presentation/subjects_screen.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/centers/presentation/center_settings_screen.dart';
import 'package:centers_app/features/centers/presentation/export_screen.dart';
import 'package:centers_app/features/centers/presentation/staff_screen.dart';
import 'package:centers_app/features/dashboards/presentation/center_dashboard_screen.dart';
import 'package:centers_app/features/dashboards/presentation/dashboard_providers.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/exams/presentation/exam_screen.dart';
import 'package:centers_app/features/exams/presentation/exams_screen.dart';
import 'package:centers_app/features/exams/presentation/grades_report_screen.dart';
import 'package:centers_app/features/exams/presentation/student_progress_screen.dart';
import 'package:centers_app/features/guardians/domain/message_models.dart';
import 'package:centers_app/features/guardians/presentation/message_lists.dart';
import 'package:centers_app/features/guardians/presentation/message_providers.dart';
import 'package:centers_app/features/guardians/presentation/messages_screen.dart';
import 'package:centers_app/features/home/presentation/home_screen.dart';
import 'package:centers_app/features/home/presentation/welcome_screen.dart';
import 'package:centers_app/features/payments/presentation/account_screen.dart';
import 'package:centers_app/features/payments/presentation/money_lists.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/payments/presentation/receipt_screen.dart';
import 'package:centers_app/features/payments/presentation/sell_screen.dart';
import 'package:centers_app/features/students/presentation/cards_screen.dart';
import 'package:centers_app/features/students/presentation/import_screen.dart';
import 'package:centers_app/features/students/presentation/scan_screen.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/features/students/presentation/student_screen.dart';
import 'package:centers_app/features/students/presentation/students_screen.dart';
import 'package:centers_app/features/teachers/presentation/center_teachers_screen.dart';
import 'package:centers_app/features/teachers/presentation/teacher_center_screen.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_students_screen.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Router of the public flavor (students, teachers, centers). Admin routes do
/// not exist here (ADR-0004).
final publicRouterProvider = Provider<GoRouter>((ref) {
  final auth = authRefreshListenable(ref);
  final router = GoRouter(
    initialLocation: AuthRoutes.welcome,
    refreshListenable: auth,
    redirect: (context, state) =>
        publicRedirect(auth.value, state.matchedLocation),
    routes: [
      GoRoute(path: '/', redirect: (_, _) => AuthRoutes.home),
      GoRoute(
        path: AuthRoutes.welcome,
        builder: (context, state) => const WelcomeScreen(),
      ),
      GoRoute(
        path: AuthRoutes.studentLogin,
        builder: (context, state) => const StudentLoginScreen(),
      ),
      GoRoute(
        path: AuthRoutes.teacherLogin,
        builder: (context, state) {
          final l10n = AppLocalizations.of(context);
          return UsernameLoginScreen(
            title: l10n.teacherLoginTitle,
            footer: TextButton(
              onPressed: () => context.push(AuthRoutes.teacherSignup),
              child: Text(l10n.noTeacherAccount),
            ),
          );
        },
      ),
      GoRoute(
        path: AuthRoutes.centerLogin,
        builder: (context, state) => UsernameLoginScreen(
          title: AppLocalizations.of(context).centerLoginTitle,
        ),
      ),
      GoRoute(
        path: AuthRoutes.teacherSignup,
        builder: (context, state) => const TeacherSignupScreen(),
      ),
      GoRoute(
        path: AuthRoutes.activate,
        builder: (context, state) => const StudentActivateScreen(),
      ),
      GoRoute(
        path: AuthRoutes.home,
        builder: (context, state) => const HomeScreen(),
      ),
      GoRoute(
        path: AuthRoutes.changePassword,
        builder: (context, state) => const ChangePasswordScreen(),
      ),
      GoRoute(
        path: AuthRoutes.deleteAccount,
        builder: (_, _) => const DeleteAccountScreen(),
      ),
      GoRoute(
        path: AuthRoutes.privacy,
        builder: (context, _) => LegalScreen(
          title: AppLocalizations.of(context).privacyPolicy,
          file: 'privacy',
        ),
      ),
      GoRoute(
        path: AuthRoutes.terms,
        builder: (context, _) => LegalScreen(
          title: AppLocalizations.of(context).termsOfUse,
          file: 'terms',
        ),
      ),
      GoRoute(
        path: CenterRoutes.export,
        builder: (_, _) => const ExportScreen(),
      ),
      GoRoute(
        path: CenterRoutes.settings,
        builder: (context, state) => const CenterSettingsScreen(),
      ),
      GoRoute(
        path: CenterRoutes.staff,
        builder: (context, state) => const StaffScreen(),
      ),
      GoRoute(
        path: CenterRoutes.subjects,
        builder: (context, state) => const SubjectsScreen(),
      ),
      GoRoute(
        path: CenterRoutes.subject(':id'),
        builder: (context, state) =>
            SubjectScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: CenterRoutes.packages,
        builder: (context, state) => const PackagesScreen(),
      ),
      GoRoute(
        path: CenterRoutes.teachers,
        builder: (context, state) => const CenterTeachersScreen(),
      ),
      GoRoute(
        path: StudentRoutes.list,
        builder: (context, state) => const StudentsScreen(),
      ),
      GoRoute(
        path: StudentRoutes.student(':id'),
        builder: (context, state) =>
            StudentScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: StudentRoutes.cards,
        builder: (context, state) => const CardsScreen(),
      ),
      GoRoute(
        path: StudentRoutes.import,
        builder: (context, state) => const ImportScreen(),
      ),
      GoRoute(
        path: StudentRoutes.scan,
        builder: (context, state) => ScanScreen(
          onStudent: (context, s) => context.push(StudentRoutes.student(s.id)),
        ),
      ),
      GoRoute(
        path: StudentRoutes.teacherScan,
        builder: (context, state) => const ScanScreen(onStudent: showStudent),
      ),
      GoRoute(
        path: StudentRoutes.teacher(':id'),
        builder: (context, state) =>
            TeacherStudentsScreen(centerId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: TeacherRoutes.center(':id'),
        builder: (context, state) =>
            TeacherCenterScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AttendanceRoutes.day(':id'),
        builder: (context, state) =>
            SessionsScreen(centerId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AttendanceRoutes.report(':id'),
        builder: (context, state) =>
            AttendanceReportScreen(centerId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AttendanceRoutes.session(':id'),
        builder: (context, state) =>
            SessionScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AttendanceRoutes.scan(':id'),
        builder: (context, state) =>
            AttendanceScanScreen(sessionId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AttendanceRoutes.student(':id'),
        builder: (context, state) =>
            StudentMonthScreen(id: state.pathParameters['id']),
      ),
      GoRoute(
        path: AttendanceRoutes.mine,
        builder: (context, state) => const StudentMonthScreen(),
      ),
      GoRoute(
        path: AttendanceRoutes.unsent,
        builder: (context, state) => const UnsentScreen(),
      ),
      GoRoute(
        path: PaymentRoutes.mine,
        builder: (context, state) => const AccountScreen(),
      ),
      GoRoute(
        path: PaymentRoutes.account(':id'),
        builder: (context, state) =>
            AccountScreen(id: state.pathParameters['id']),
      ),
      GoRoute(
        path: PaymentRoutes.sell(':id'),
        builder: (context, state) => SellScreen(
          studentId: state.pathParameters['id']!,
          renew: state.uri.queryParameters['renew'],
          subject: state.uri.queryParameters['subject'],
        ),
      ),
      GoRoute(
        path: PaymentRoutes.receiptsOf(':id'),
        builder: (context, state) =>
            ReceiptsScreen(studentId: state.pathParameters['id']),
      ),
      GoRoute(
        path: PaymentRoutes.receipts,
        builder: (context, state) => const ReceiptsScreen(),
      ),
      GoRoute(
        path: PaymentRoutes.receipt([':ids']),
        builder: (context, state) =>
            ReceiptScreen(ids: state.pathParameters['ids']!),
      ),
      GoRoute(
        path: PaymentRoutes.dues,
        builder: (context, state) => const DuesScreen(),
      ),
      GoRoute(
        path: PaymentRoutes.renewals,
        builder: (context, state) => const RenewalsScreen(),
      ),
      GoRoute(
        path: AccountingRoutes.center,
        builder: (context, state) => const CenterAccountsScreen(),
      ),
      GoRoute(
        path: AccountingRoutes.teacher(':id'),
        builder: (context, state) =>
            TeacherReportScreen(teacherId: state.pathParameters['id']),
      ),
      GoRoute(
        path: AccountingRoutes.mine,
        builder: (context, state) => const MyDuesScreen(),
      ),
      GoRoute(
        path: AccountingRoutes.mineIn(':id'),
        builder: (context, state) =>
            TeacherReportScreen(centerId: state.pathParameters['id']),
      ),
      GoRoute(
        path: DashboardRoutes.center,
        builder: (_, _) => const CenterDashboardScreen(),
      ),
      GoRoute(
        path: BillingRoutes.home,
        builder: (_, _) => const BillingScreen(),
      ),
      GoRoute(
        path: BillingRoutes.invoices,
        builder: (_, _) => const InvoicesScreen(),
      ),
      GoRoute(
        path: BillingRoutes.invoice(':id'),
        builder: (_, state) => InvoiceScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: MessageRoutes.home,
        builder: (_, _) => const MessagesScreen(),
      ),
      GoRoute(
        path: MessageRoutes.log,
        builder: (_, _) => const MessageLogScreen(),
      ),
      GoRoute(
        path: MessageRoutes.preview,
        builder: (_, state) => WeeklyPreviewScreen(
          studentId: state.uri.queryParameters['student'],
        ),
      ),
      for (final s in ConsentState.values)
        GoRoute(
          path: MessageRoutes.consents(s),
          builder: (_, _) => ConsentsScreen(state: s),
        ),
      GoRoute(path: CashRoutes.box, builder: (_, _) => const CashboxScreen()),
      GoRoute(
        path: CashRoutes.entries,
        builder: (_, _) => const CashEntriesScreen(),
      ),
      GoRoute(
        path: CashRoutes.close,
        builder: (_, _) => const CloseDayScreen(),
      ),
      GoRoute(
        path: CashRoutes.days,
        builder: (_, _) => const ClosedDaysScreen(),
      ),
      GoRoute(
        path: CashRoutes.report,
        builder: (_, _) => const CashReportScreen(),
      ),
      GoRoute(
        path: ExamRoutes.center(':id'),
        builder: (context, state) =>
            ExamsScreen(centerId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: ExamRoutes.report(':id'),
        builder: (context, state) =>
            GradesReportScreen(centerId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: ExamRoutes.exam(':id'),
        builder: (context, state) =>
            ExamScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: ExamRoutes.student(':id'),
        builder: (context, state) =>
            StudentProgressScreen(id: state.pathParameters['id']),
      ),
      GoRoute(
        path: ExamRoutes.mine,
        builder: (context, state) => const StudentProgressScreen(),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
