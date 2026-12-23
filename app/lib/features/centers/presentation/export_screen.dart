import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/logging/app_log.dart';
import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/features/centers/domain/center_export.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

typedef _Column = (String, ExportValue);

/// A copy of everything the center recorded, for its owner to keep.
class ExportScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends ConsumerState<ExportScreen> {
  /// Rows received so far; null when nothing is running.
  int? _rows;

  Future<void> _start() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(centerRepositoryProvider);
    final export = ref.read(tableExportProvider);
    setState(() => _rows = 0);
    final files = <String, ExportTable>{};
    for (final part in ExportPart.values) {
      final columns = _columns(l10n, part);
      final rows = <List<String>>[];
      String? after;
      do {
        final page = await repository.exportPage(part, after: after);
        if (!mounted) return;
        switch (page) {
          case Err():
            setState(() => _rows = null);
            reportResult(context, page, '');
            return;
          case Ok(:final value):
            for (final row in value.rows) {
              rows.add([
                for (final (i, column) in columns.indexed)
                  _text(l10n, column.$2, row[i]),
              ]);
            }
            after = value.next;
            setState(() => _rows = _rows! + value.rows.length);
        }
      } while (after != null);
      files[part.name] = (
        title: '',
        subtitle: '',
        headers: [for (final c in columns) c.$1],
        rows: rows,
      );
    }
    try {
      await export.shareAll(files);
    } on Object catch (e, stack) {
      AppLog.error(e, stack);
      messenger.showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
    }
    if (mounted) setState(() => _rows = null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final rows = _rows;
    return AuthPage(
      title: l10n.exportCenter,
      children: [
        Text(l10n.exportCenterWhat),
        const SizedBox(height: 12),
        Text(l10n.exportCenterCare),
        const SizedBox(height: 24),
        if (rows != null) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              l10n.exportCenterRows(rows),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 12),
        ],
        SubmitButton(
          label: l10n.exportCenterStart,
          busy: rows != null,
          onPressed: _start,
        ),
      ],
    );
  }
}

/// In the order the server sends them.
List<_Column> _columns(AppLocalizations l10n, ExportPart part) {
  final number = (l10n.studentNumberLabel, ExportValue.text);
  final name = (l10n.exportStudent, ExportValue.text);
  final subject = (l10n.exportSubject, ExportValue.text);
  final day = (l10n.exportDay, ExportValue.day);
  return switch (part) {
    ExportPart.students => [
      number,
      name,
      (l10n.gradeLabel, ExportValue.text),
      (l10n.phoneLabel, ExportValue.text),
      (l10n.exportAdded, ExportValue.instant),
      (l10n.exportArchived, ExportValue.instant),
      (l10n.notesLabel, ExportValue.text),
    ],
    ExportPart.guardians => [
      number,
      name,
      (l10n.exportGuardian, ExportValue.text),
      (l10n.guardianPhoneLabel, ExportValue.text),
      (l10n.relationLabel, ExportValue.code),
      (l10n.exportPrimary, ExportValue.yesNo),
    ],
    ExportPart.subscriptions => [
      number,
      name,
      subject,
      (l10n.exportKind, ExportValue.code),
      (l10n.exportFrom, ExportValue.day),
      (l10n.exportTo, ExportValue.day),
      (l10n.exportSessions, ExportValue.text),
      (l10n.exportUsed, ExportValue.text),
      (l10n.exportPrice, ExportValue.money),
      (l10n.exportDiscount, ExportValue.money),
      (l10n.exportPaid, ExportValue.money),
      (l10n.exportCancelled, ExportValue.instant),
    ],
    ExportPart.payments => [
      (l10n.exportReceipt, ExportValue.text),
      day,
      number,
      name,
      (l10n.exportKind, ExportValue.code),
      (l10n.exportAmount, ExportValue.money),
      (l10n.methodLabel, ExportValue.code),
      (l10n.exportCollector, ExportValue.text),
      (l10n.exportReason, ExportValue.text),
    ],
    ExportPart.attendance => [
      day,
      subject,
      number,
      name,
      (l10n.exportStatus, ExportValue.code),
      (l10n.exportAt, ExportValue.instant),
    ],
    ExportPart.grades => [
      day,
      subject,
      (l10n.exportExam, ExportValue.text),
      number,
      name,
      (l10n.exportScore, ExportValue.text),
      (l10n.exportOutOf, ExportValue.text),
    ],
  };
}

String _text(AppLocalizations l10n, ExportValue kind, Object? value) =>
    switch ((kind, value)) {
      (_, null) => '',
      (ExportValue.money, final int piasters) => Money.fromPiasters(
        piasters,
      ).inputText,
      (ExportValue.instant, final String at) => _instant(DateTime.parse(at)),
      (ExportValue.yesNo, final bool yes) => yes ? l10n.exportYes : '',
      (ExportValue.code, final String code) => _code(l10n, code),
      _ => '$value',
    };

/// Sorts and reads well in a spreadsheet: 2026-12-23 16:05.
String _instant(DateTime at) {
  final local = CenterTime().local(at);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// Codes of the server; "other" is a relation or a way to pay.
String _code(AppLocalizations l10n, String code) => switch (code) {
  'present' => l10n.attendancePresent,
  'absent' => l10n.attendanceAbsent,
  'excused' => l10n.attendanceExcused,
  'void' => l10n.exportVoided,
  'payment' => l10n.exportPaid,
  'refund' => l10n.exportRefund,
  'cash' => l10n.methodCash,
  'wallet' => l10n.methodWallet,
  'bank' => l10n.methodBank,
  'package' => l10n.exportPackage,
  'monthly' => l10n.priceMonthly,
  'session_bundle' => l10n.exportBundle,
  'per_session' => l10n.exportPerSession,
  'father' => l10n.relationFather,
  'mother' => l10n.relationMother,
  'other' => l10n.exportOther,
  _ => code,
};
