import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/presentation/schedule_text.dart';
import 'package:centers_app/features/centers/domain/center_models.dart';
import 'package:centers_app/features/centers/presentation/center_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

class CenterSettingsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AuthPage(
    title: AppLocalizations.of(context).settingsTitle,
    children: [
      AsyncResultView(
        value: ref.watch(centerAccessProvider),
        onRetry: () => ref.invalidate(centerAccessProvider),
        builder: (_, access) => _SettingsForm(access.settings),
      ),
    ],
  );
}

class _SettingsForm extends ConsumerStatefulWidget {
  const new(this.settings);

  final CenterSettings settings;

  @override
  ConsumerState<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends ConsumerState<_SettingsForm> {
  final _form = GlobalKey<FormState>();
  late String _name = widget.settings.name;
  late String _sessions = '${widget.settings.endingAlertSessions}';
  late String _days = '${widget.settings.endingAlertDays}';
  late bool _code = widget.settings.requireActivationCode;
  late bool _teachers = widget.settings.teachersRecordAttendance;
  late bool _absence = widget.settings.absenceConsumesSession;
  late int _weekday = widget.settings.reportWeekday;
  late String _time = widget.settings.reportTime;
  bool _busy = false;

  Future<void> _save() async {
    final centerId = ref.read(centerIdProvider);
    if (_busy || centerId == null || !_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final result = await ref
        .read(centerRepositoryProvider)
        .saveSettings(
          centerId,
          CenterSettings(
            name: _name.trim(),
            code: widget.settings.code,
            requireActivationCode: _code,
            teachersRecordAttendance: _teachers,
            absenceConsumesSession: _absence,
            endingAlertSessions: int.parse(_sessions.trim()),
            endingAlertDays: int.parse(_days.trim()),
            reportWeekday: _weekday,
            reportTime: _time,
          ),
        );
    if (!mounted) return;
    setState(() => _busy = false);
    if (reportResult(context, result, AppLocalizations.of(context).saved)) {
      ref.invalidate(centerAccessProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          FormInput(
            label: l10n.centerNameLabel,
            initial: _name,
            validator: FormRules.length(l10n),
            onChanged: (v) => _name = v,
          ),
          SwitchListTile(
            title: Text(l10n.requireCodeSetting),
            subtitle: Text(l10n.requireCodeHint),
            value: _code,
            onChanged: (v) => setState(() => _code = v),
          ),
          SwitchListTile(
            title: Text(l10n.teachersAttendanceSetting),
            value: _teachers,
            onChanged: (v) => setState(() => _teachers = v),
          ),
          SwitchListTile(
            title: Text(l10n.absenceSetting),
            subtitle: Text(l10n.absenceHint),
            value: _absence,
            onChanged: (v) => setState(() => _absence = v),
          ),
          Text(
            l10n.endingAlertTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          FormInput(
            label: l10n.endingSessionsLabel,
            initial: _sessions,
            numeric: true,
            validator: FormRules.number(l10n, 0, 20),
            onChanged: (v) => _sessions = v,
          ),
          FormInput(
            label: l10n.endingDaysLabel,
            initial: _days,
            numeric: true,
            validator: FormRules.number(l10n, 0, 60),
            onChanged: (v) => _days = v,
          ),
          Text(
            l10n.guardianReportTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          DropdownButtonFormField<int>(
            initialValue: _weekday,
            decoration: InputDecoration(labelText: l10n.dayLabel),
            items: [
              for (final d in weekOrder)
                DropdownMenuItem(value: d, child: Text(weekdayName(l10n, d))),
            ],
            onChanged: (v) => _weekday = v ?? _weekday,
          ),
          TimeInput(value: _time, onChanged: (v) => setState(() => _time = v)),
          const SizedBox(height: 8),
          SubmitButton(label: l10n.save, busy: _busy, onPressed: _save),
        ],
      ),
    );
  }
}
