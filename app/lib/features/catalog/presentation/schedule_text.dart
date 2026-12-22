import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// 0 is Sunday.
String weekdayName(AppLocalizations l10n, int weekday) => DateFormat.EEEE(
  l10n.localeName,
).format(DateTime.utc(2023, 1, 1 + weekday)); // 1 January 2023 is a Sunday.

DateTime _clock(String hhmm) => DateTime.utc(
  2023,
  1,
  1,
  int.parse(hhmm.substring(0, 2)),
  int.parse(hhmm.substring(3, 5)),
);

/// `16:00` or `16:00:00` → `4:00 م`.
String clockText(AppLocalizations l10n, String hhmm) =>
    DateFormat.jm(l10n.localeName).format(_clock(hhmm));

String slotText(AppLocalizations l10n, ScheduleSlot slot) {
  final end = _clock(slot.startsAt).add(Duration(minutes: slot.minutes));
  return l10n.slotLine(
    weekdayName(l10n, slot.weekday),
    clockText(l10n, slot.startsAt),
    DateFormat.jm(l10n.localeName).format(end),
  );
}

/// Picks a wall-clock time at the center as `HH:mm`.
class TimeInput extends StatelessWidget {
  const new({required this.value, required this.onChanged, super.key});

  final String value;
  final ValueChanged<String> onChanged;

  Future<void> _pick(BuildContext context) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_clock(value)),
    );
    if (picked == null) return;
    String two(int n) => n.toString().padLeft(2, '0');
    onChanged('${two(picked.hour)}:${two(picked.minute)}');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.schedule),
      title: Text(l10n.timeLabel),
      trailing: Text(
        clockText(l10n, value),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      onTap: () => _pick(context),
    );
  }
}
