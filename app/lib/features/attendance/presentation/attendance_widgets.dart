import 'package:centers_app/core/export/table_export.dart';
import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Shape and color; the text next to it says the same.
class StatusIcon extends StatelessWidget {
  const new(this.status, {super.key});

  final AttendanceStatus? status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return switch (status) {
      AttendanceStatus.present => const Icon(
        Icons.check_circle,
        color: AppColors.success,
      ),
      AttendanceStatus.absent => Icon(Icons.cancel, color: colors.error),
      AttendanceStatus.excused => Icon(
        Icons.event_busy,
        color: colors.onSurfaceVariant,
      ),
      null => Icon(Icons.circle_outlined, color: colors.outline),
    };
  }
}

/// Steps through months; the future has no attendance.
class MonthBar extends StatelessWidget {
  const new({required this.month, required this.onChanged, super.key});

  final Month month;
  final ValueChanged<Month> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final last = month.first == Month.of(centerToday()).first;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          tooltip: l10n.previousMonth,
          icon: const Icon(Icons.chevron_left),
          onPressed: () => onChanged(month.plus(-1)),
        ),
        Flexible(
          child: Text(
            DateFormat.yMMMM(l10n.localeName).format(month.start),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        IconButton(
          tooltip: l10n.nextMonth,
          icon: const Icon(Icons.chevron_right),
          onPressed: last ? null : () => onChanged(month.plus(1)),
        ),
      ],
    );
  }
}

/// A whole month, or any range of days when one is picked.
typedef Period = ({Month month, DateTimeRange? range});

extension PeriodDays on Period {
  static String _day(DateTime d) => DateFormat('yyyy-MM-dd', 'en').format(d);

  /// First and last day, `yyyy-MM-dd`.
  String get from => range == null ? month.first : _day(range!.start);
  String get to => range == null ? month.last : _day(range!.end);
}

/// Steps through months, or picks any range of days.
class PeriodBar extends StatelessWidget {
  const new({required this.period, required this.onChanged, super.key});

  final Period period;
  final ValueChanged<Period> onChanged;

  Future<void> _pick(BuildContext context) async {
    final today = DateTime.parse(centerToday());
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(today.year - 5),
      lastDate: today,
      initialDateRange: period.range,
    );
    if (range != null) onChanged((month: period.month, range: range));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final month = period.month;
    return Row(
      children: [
        Expanded(
          child: period.range == null
              ? MonthBar(
                  month: month,
                  onChanged: (m) => onChanged((month: m, range: null)),
                )
              : Text(
                  l10n.periodLine(l10n.day(period.from), l10n.day(period.to)),
                  textAlign: TextAlign.center,
                ),
        ),
        if (period.range != null)
          IconButton(
            tooltip: l10n.backToMonth,
            icon: const Icon(Icons.close),
            onPressed: () => onChanged((month: month, range: null)),
          ),
        IconButton(
          tooltip: l10n.pickPeriod,
          icon: const Icon(Icons.date_range),
          onPressed: () => _pick(context),
        ),
      ],
    );
  }
}

/// "Share or print" as PDF or CSV.
class ExportMenu extends ConsumerWidget {
  const new({required this.table, super.key});

  /// Built when the user asks for the file.
  final ExportTable Function() table;

  Future<void> _share(
    BuildContext context,
    WidgetRef ref,
    ExportFormat format,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = AppLocalizations.of(context).exportFailed;
    try {
      await ref.read(tableExportProvider).share(table(), format);
    } on Object {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return PopupMenuButton<ExportFormat>(
      tooltip: l10n.exportFile,
      icon: const Icon(Icons.ios_share),
      onSelected: (format) => _share(context, ref, format),
      itemBuilder: (_) => [
        PopupMenuItem(value: ExportFormat.pdf, child: Text(l10n.exportPdf)),
        PopupMenuItem(value: ExportFormat.csv, child: Text(l10n.exportCsv)),
      ],
    );
  }
}

/// The mandatory reason of a correction, kept in its history.
class ReasonInput extends StatelessWidget {
  const new({required this.onChanged, super.key});

  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FormInput(
      label: l10n.reasonLabel,
      validator: (v) => (v ?? '').trim().length < 3 ? l10n.reasonRule : null,
      onChanged: onChanged,
    );
  }
}
