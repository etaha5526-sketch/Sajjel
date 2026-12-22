import 'package:intl/intl.dart';
import 'package:timezone/data/latest_10y.dart' as data;
import 'package:timezone/timezone.dart' as tz;

/// Shows server times (UTC) in the center's own time zone, whatever the phone
/// is set to. Egypt changes its clock twice a year, so never add a fixed
/// offset (CLAUDE.md §4, A12).
class CenterTime {
  factory({String timezone = 'Africa/Cairo'}) {
    if (!_loaded) {
      data.initializeTimeZones();
      _loaded = true;
    }
    return CenterTime._(tz.getLocation(timezone));
  }

  new _(this._location);

  static bool _loaded = false;

  final tz.Location _location;

  DateTime local(DateTime instant) => tz.TZDateTime.from(instant, _location);

  /// The instant of a wall-clock time at the center, for example a session
  /// starting at 16:00.
  DateTime instant(int year, int month, int day, [int hour = 0, int min = 0]) =>
      tz.TZDateTime(_location, year, month, day, hour, min).toUtc();

  /// The center's calendar date, as the database's `business_date`.
  String businessDate(DateTime instant) {
    final d = local(instant);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  String date(DateTime instant, String locale) =>
      DateFormat.yMMMEd(locale).format(local(instant));

  String time(DateTime instant, String locale) =>
      DateFormat.jm(locale).format(local(instant));
}
