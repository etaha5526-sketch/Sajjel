import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/domain/admin_repository.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Who did what and when, for the platform or for one center.
class AuditScreen extends ConsumerStatefulWidget {
  const new({this.centerId, super.key});

  final String? centerId;

  @override
  ConsumerState<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends ConsumerState<AuditScreen> {
  bool _security = false;
  final _time = CenterTime();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.adminAudit)),
      body: Column(
        children: [
          SwitchListTile(
            title: Text(l10n.auditSecurityOnly),
            subtitle: Text(l10n.auditSecurityHint),
            value: _security,
            onChanged: (on) => setState(() => _security = on),
          ),
          Expanded(
            child: PagedList<AuditEntry>(
              key: ValueKey(_security),
              pageSize: AdminRepository.pageSize,
              load: (after) => ref
                  .read(adminRepositoryProvider)
                  .audit(
                    securityOnly: _security,
                    centerId: widget.centerId,
                    after: after,
                  ),
              itemBuilder: (context, e) => ListTile(
                title: Text(auditActionLabel(l10n, e.action)),
                subtitle: Text(
                  [
                    ?e.actor,
                    ?e.center,
                    '${_time.date(e.at, locale)} ${_time.time(e.at, locale)}',
                  ].join(' · '),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Readable name of an audit action; an action without one shows its code.
String auditActionLabel(AppLocalizations l10n, String action) =>
    switch (action) {
      'auth.login' => l10n.auditLogin,
      'auth.lockout' || 'auth.activation_lockout' => l10n.auditLockout,
      'account.password_change' => l10n.auditPasswordChange,
      'account.password_reset' => l10n.auditPasswordReset,
      'account.disable' => l10n.auditDisable,
      'account.enable' => l10n.auditEnable,
      'account.deletion_ask' => l10n.auditDeletionAsk,
      'account.deletion_cancel' => l10n.auditDeletionCancel,
      'account.deletion_done' => l10n.auditDeletionDone,
      'center.export' => l10n.auditCenterExport,
      'admin.bootstrap' => l10n.auditBootstrap,
      'admin.students_list' => l10n.auditStudentsList,
      'admin.student_view' => l10n.auditStudentView,
      'center.create' => l10n.auditCenterCreate,
      'center.update' => l10n.auditCenterUpdate,
      'center.plan_set' => l10n.auditCenterPlan,
      'invoice.issue' => l10n.auditInvoiceIssue,
      'invoice.pay' => l10n.auditInvoicePay,
      'invoice.undo_payment' => l10n.auditInvoiceUndo,
      'invoice.extend' => l10n.auditInvoiceExtend,
      'billing_terms.set' => l10n.auditBillingTerms,
      'platform_plan.save' => l10n.auditPlanSave,
      'platform_plan.archive' => l10n.auditPlanArchive,
      'staff.create' => l10n.auditStaffCreate,
      'student.register' => l10n.auditStudentRegister,
      'student.activate' => l10n.auditStudentActivate,
      'student.update' => l10n.auditStudentUpdate,
      'student.import' => l10n.auditStudentImport,
      'student.archive' => l10n.auditStudentArchive,
      'student.restore' => l10n.auditStudentRestore,
      'student.cards' || 'student.card_renew' => l10n.auditStudentCards,
      'enrollment.create' ||
      'enrollment.move' ||
      'enrollment.end' => l10n.auditEnrollment,
      'guardian.create' ||
      'guardian.update' ||
      'guardian.remove' => l10n.auditGuardian,
      'guardian.consent' => l10n.auditConsent,
      'teacher.signup' => l10n.auditTeacherSignup,
      'subject.create' || 'subject.update' => l10n.auditSubjectSave,
      'subject.archive' => l10n.auditSubjectArchive,
      'subject.price_set' => l10n.auditSubjectPrice,
      'package.create' ||
      'package.update' ||
      'package.rename' => l10n.auditPackageSave,
      'package.archive' => l10n.auditPackageArchive,
      'group.save' => l10n.auditGroupSave,
      'group.archive' => l10n.auditGroupArchive,
      'schedule.add' || 'schedule.remove' => l10n.auditSchedule,
      'teacher.invite' => l10n.auditTeacherInvite,
      'teacher.invite_cancel' => l10n.auditTeacherInviteCancel,
      'teacher.invite_accept' => l10n.auditTeacherInviteAccept,
      'teacher.invite_reject' => l10n.auditTeacherInviteReject,
      'teacher.agreement_set' => l10n.auditTeacherShare,
      'teacher.remove' => l10n.auditTeacherRemove,
      'session.create' => l10n.auditSessionCreate,
      'session.cancel' => l10n.auditSessionCancel,
      'session.close' => l10n.auditSessionClose,
      'session.reopen' => l10n.auditSessionReopen,
      'attendance.correct' => l10n.auditAttendanceCorrect,
      'whatsapp.settings' => l10n.auditWhatsappSettings,
      'whatsapp.retry' => l10n.auditWhatsappRetry,
      'whatsapp.template' => l10n.auditWhatsappTemplate,
      'feature_flag.set' => l10n.auditFeature,
      _ => action,
    };
