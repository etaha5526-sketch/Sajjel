import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/money/money.dart';

/// How a subject is paid for. Values match the database enum `price_model`.
enum PriceModel {
  monthly('monthly'),
  sessionBundle('session_bundle'),
  perSession('per_session');

  new(this.wire);

  final String wire;

  static PriceModel parse(Object? wire) =>
      values.firstWhere((m) => m.wire == wire);
}

final class SubjectPrice {
  const new({
    required this.model,
    required this.amount,
    this.sessions,
    this.validityDays,
    this.id = '',
  });

  new fromJson(Json j)
    : id = j['id']! as String,
      model = PriceModel.parse(j['model']),
      amount = Money.fromPiasters(j['amount_piasters']! as int),
      sessions = j['sessions_count'] as int?,
      validityDays = j['validity_days'] as int?;

  /// What a sale refers to; a new price has none yet.
  final String id;
  final PriceModel model;
  final Money amount;

  /// Bundles only.
  final int? sessions;
  final int? validityDays;
}

final class SubjectGroup {
  new fromJson(Json j) : id = j['id']! as String, name = j['name']! as String;

  final String id;
  final String name;
}

/// The week in Egypt starts on Saturday; 0 is Sunday as in the database.
const weekOrder = [6, 0, 1, 2, 3, 4, 5];

/// One weekly time of a subject or of one of its groups.
final class ScheduleSlot {
  new fromJson(Json j)
    : id = j['id']! as String,
      groupId = j['group_id'] as String?,
      weekday = j['weekday']! as int,
      startsAt = j['starts_at']! as String,
      minutes = j['duration_minutes']! as int;

  final String id;
  static int byWeek(ScheduleSlot a, ScheduleSlot b) => a.weekday != b.weekday
      ? weekOrder.indexOf(a.weekday) - weekOrder.indexOf(b.weekday)
      : a.startsAt.compareTo(b.startsAt);

  final String? groupId;

  /// 0 is Sunday.
  final int weekday;

  /// `HH:mm:ss`, center time.
  final String startsAt;
  final int minutes;
}

final class Subject {
  new fromJson(Json j)
    : id = j['id']! as String,
      name = j['name']! as String,
      grade = j['grade'] as String?,
      teacherId = j['teacher_user_id'] as String?,
      prices = jsonList(j['subject_prices'], SubjectPrice.fromJson),
      groups = jsonList(j['subject_groups'], SubjectGroup.fromJson),
      slots = jsonList(j['schedule_slots'], ScheduleSlot.fromJson)
        ..sort(ScheduleSlot.byWeek);

  final String id;
  final String name;
  final String? grade;
  final String? teacherId;
  final List<SubjectPrice> prices;
  final List<SubjectGroup> groups;
  final List<ScheduleSlot> slots;

  String get title => [name, ?grade].join(' · ');

  String? groupName(String? id) {
    for (final g in groups) {
      if (g.id == id) return g.name;
    }
    return null;
  }
}

/// A teacher who can be given subjects in this center.
typedef TeacherOption = ({String id, String name});

/// One subject of a package and its part of the price in basis points.
typedef PackageItem = ({String subjectId, int shareBp});

final class Package {
  new fromJson(Json j)
    : this._(j, (j['package_versions']! as List).first as Json);

  new _(Json j, Json version)
    : id = j['id']! as String,
      name = j['name']! as String,
      versionId = version['id']! as String,
      price = Money.fromPiasters(version['price_piasters']! as int),
      validityDays = version['validity_days']! as int,
      items = jsonList(
        version['package_subjects'],
        (i) => (
          subjectId: i['subject_id']! as String,
          shareBp: i['share_bp']! as int,
        ),
      );

  final String id;
  final String name;

  /// The terms on sale now; a sale refers to these.
  final String versionId;
  final Money price;
  final int validityDays;
  final List<PackageItem> items;
}

/// Splits 100% over [count] subjects; the first ones take the remainder.
List<int> evenShares(int count) => [
  for (var i = 0; i < count; i++) 10000 ~/ count + (i < 10000 % count ? 1 : 0),
];
