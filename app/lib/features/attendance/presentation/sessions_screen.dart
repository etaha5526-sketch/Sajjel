import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/data_page.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:centers_app/features/attendance/presentation/attendance_providers.dart';
import 'package:centers_app/features/attendance/presentation/offline_bar.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/presentation/schedule_text.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/features/teachers/presentation/teacher_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The sessions of one day at one center; a teacher sees his own only.
class SessionsScreen extends ConsumerStatefulWidget {
  const new({required this.centerId, super.key});

  final String centerId;

  @override
  ConsumerState<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends ConsumerState<SessionsScreen> {
  /// Null is today.
  String? _date;

  DayQuery get _query => (centerId: widget.centerId, date: _date);

  Future<void> _pickDay() async {
    final today = DateTime.parse(centerToday());
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_date ?? centerToday()),
      firstDate: DateTime(today.year - 1, today.month, today.day),
      lastDate: today.add(const Duration(days: 60)),
    );
    if (picked == null || !mounted) return;
    final date = DateTime.utc(
      picked.year,
      picked.month,
      picked.day,
    ).toIso8601String().substring(0, 10);
    setState(() => _date = date == centerToday() ? null : date);
  }

  Future<void> _add(List<Subject> subjects) async {
    final l10n = AppLocalizations.of(context);
    var subject = subjects.first;
    String? group;
    final now = CenterTime().local(DateTime.now());
    var time = '${now.hour.toString().padLeft(2, '0')}:00';
    var minutes = '120';
    final day = DateTime.parse(_date ?? centerToday());
    final saved = await showFormDialog<String>(
      context,
      title: l10n.addSession,
      conflict: l10n.sessionExists,
      fields: (update) => [
        DropdownButtonFormField<Subject>(
          initialValue: subject,
          isExpanded: true,
          decoration: InputDecoration(labelText: l10n.subjectTitle),
          items: [
            for (final s in subjects)
              DropdownMenuItem(value: s, child: Text(s.title)),
          ],
          onChanged: (v) => update(() {
            subject = v ?? subject;
            group = null;
          }),
        ),
        if (subject.groups.isNotEmpty)
          DropdownButtonFormField<String?>(
            key: ValueKey(subject.id),
            initialValue: group,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.groupLabel),
            items: [
              DropdownMenuItem(child: Text(l10n.wholeSubject)),
              for (final g in subject.groups)
                DropdownMenuItem(value: g.id, child: Text(g.name)),
            ],
            onChanged: (v) => group = v,
          ),
        TimeInput(value: time, onChanged: (v) => update(() => time = v)),
        FormInput(
          label: l10n.minutesLabel,
          initial: minutes,
          numeric: true,
          validator: FormRules.number(l10n, 15, 480),
          onChanged: (v) => minutes = v,
        ),
      ],
      save: () => ref
          .read(attendanceRepositoryProvider)
          .create(
            subjectId: subject.id,
            groupId: group,
            startsAt: CenterTime().instant(
              day.year,
              day.month,
              day.day,
              int.parse(time.substring(0, 2)),
              int.parse(time.substring(3, 5)),
            ),
            minutes: int.parse(minutes.trim()),
          ),
    );
    if (saved != null) ref.invalidate(dayProvider);
  }

  Future<void> _open(String location) async {
    await context.push(location);
    if (mounted) ref.invalidate(dayProvider);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final subjects = attendanceSubjects(ref, widget.centerId);
    final value = ref.watch(dayProvider(_query));
    final staff = ref.watch(centerIdProvider) == widget.centerId;
    final sessions = switch (value.value) {
      Ok(:final value) => value,
      _ => const <DaySession>[],
    };
    // A teacher's own center setting is not known before the first session;
    // the server refuses if it is off.
    final record = staff
        ? canDo(ref, StaffPermission.attendanceRecord)
        : sessions.isEmpty ||
              sessions.any(
                (s) =>
                    s.session.canRecord ||
                    s.session.status == SessionStatus.cancelled,
              );
    final day = _date ?? centerToday();
    return DataPage<List<DaySession>>(
      title: _date == null
          ? l10n.sessionsToday
          : CenterTime().date(
              DateTime.parse('${_date}T12:00Z'),
              l10n.localeName,
            ),
      value: value,
      header: const OfflineBar(),
      onRefresh: () => ref.invalidate(dayProvider),
      actions: [
        IconButton(
          tooltip: l10n.otherDay,
          icon: const Icon(Icons.calendar_month),
          onPressed: _pickDay,
        ),
        IconButton(
          tooltip: l10n.attendanceReport,
          icon: const Icon(Icons.summarize_outlined),
          onPressed: () =>
              context.push(AttendanceRoutes.report(widget.centerId)),
        ),
      ],
      addLabel: l10n.addSession,
      onAdd: record && subjects.isNotEmpty ? () => _add(subjects) : null,
      builder: (context, all) {
        final late = [
          for (final s in all)
            if (s.session.date != day) s,
        ];
        final now = [
          for (final s in all)
            if (s.session.date == day) s,
        ];
        return [
          if (late.isNotEmpty) ...[
            SectionTitle(l10n.sessionsStillOpen),
            for (final s in late) _SessionCard(s, showDate: true, open: _open),
            SectionTitle(l10n.sessionsToday),
          ],
          if (now.isEmpty)
            EmptyView(
              message: record ? l10n.noSessionsToday : l10n.noSessionsReadOnly,
            ),
          for (final s in now) _SessionCard(s, open: _open),
        ];
      },
    );
  }
}

class _SessionCard extends StatelessWidget {
  const new(this.day, {required this.open, this.showDate = false});

  final DaySession day;
  final bool showDate;
  final Future<void> Function(String location) open;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final s = day.session;
    final scan = s.canRecord && s.status == SessionStatus.scheduled;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: switch (s.status) {
              SessionStatus.scheduled => const IconBadge(
                Icons.event_available_rounded,
                AppAccent.green,
              ),
              SessionStatus.closed => const IconBadge(
                Icons.task_alt_rounded,
                AppAccent.blue,
              ),
              SessionStatus.cancelled => const IconBadge(
                Icons.event_busy_rounded,
                AppAccent.coral,
              ),
            },
            title: Text(s.title),
            subtitle: Text(
              [
                if (showDate) CenterTime().date(s.startsAt, l10n.localeName),
                sessionTime(l10n, s),
                ?s.teacher,
                switch (s.status) {
                  SessionStatus.scheduled => l10n.sessionCounts(
                    day.present,
                    day.expected,
                  ),
                  SessionStatus.closed =>
                    '${l10n.sessionClosedMark} · '
                        '${l10n.sessionCountsClosed(day.present, day.absent)}',
                  SessionStatus.cancelled => l10n.sessionCancelledMark,
                },
              ].join('\n'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => open(AttendanceRoutes.session(s.id)),
          ),
          if (scan)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: FilledButton.icon(
                onPressed: () => open(AttendanceRoutes.scan(s.id)),
                icon: const Icon(Icons.qr_code_scanner),
                label: Text(l10n.scanAttendance),
              ),
            ),
        ],
      ),
    );
  }
}
