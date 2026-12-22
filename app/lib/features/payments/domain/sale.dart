import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';

/// Something a student can subscribe to: a package, or a month or a number of
/// sessions of one subject. Single sessions are paid at the door instead.
final class SaleItem {
  const new({
    required this.kind,
    required this.title,
    required this.price,
    required this.subjectIds,
    this.priceId,
    this.packageVersionId,
    this.packageId,
    this.sessions,
    this.days,
  });

  final SubscriptionKind kind;
  final String title;
  final Money price;
  final Set<String> subjectIds;

  /// One of these two says what is sold.
  final String? priceId;
  final String? packageVersionId;
  final String? packageId;

  /// Bundles only.
  final int? sessions;

  /// Null for a calendar month.
  final int? days;

  String endsOn(String start) => switch (days) {
    final days? => addDays(start, days - 1),
    null => addDays(monthStart(start, 1), -1),
  };

  /// The same thing on sale today as [old], maybe at a new price.
  bool renews(Subscription old) =>
      kind == old.kind &&
      (kind == SubscriptionKind.package
          ? packageId == old.packageId
          : old.subjectIds.any(subjectIds.contains));
}

/// Packages first, then the subjects in their own order.
List<SaleItem> saleItems(List<Subject> subjects, List<Package> packages) => [
  for (final p in packages)
    SaleItem(
      kind: SubscriptionKind.package,
      title: p.name,
      price: p.price,
      subjectIds: {for (final i in p.items) i.subjectId},
      packageVersionId: p.versionId,
      packageId: p.id,
      days: p.validityDays,
    ),
  for (final s in subjects)
    for (final p in s.prices)
      if (p.model != PriceModel.perSession)
        SaleItem(
          kind: p.model == PriceModel.monthly
              ? SubscriptionKind.monthly
              : SubscriptionKind.sessionBundle,
          title: s.title,
          price: p.amount,
          subjectIds: {s.id},
          priceId: p.id,
          sessions: p.sessions,
          days: p.model == PriceModel.monthly ? null : p.validityDays,
        ),
];

/// Sessions attended without paying that move into the subscription when
/// [item] is sold from [start]. The server decides; this only shows it before
/// (the same rule as `cover_door_sessions`, A68).
List<Subscription> coveredSessions(
  SaleItem item,
  String start,
  StudentAccount account,
) {
  final end = item.endsOn(start);
  final all = [
    for (final s in _unpaidSessions(item, account))
      if (s.startsOn.compareTo(start) >= 0 && s.startsOn.compareTo(end) <= 0) s,
  ];
  return all.take(item.sessions ?? all.length).toList();
}

/// Oldest first; a partly paid session stays as it is.
List<Subscription> _unpaidSessions(SaleItem item, StudentAccount account) => [
  for (final s in account.subscriptions)
    if (s.kind == SubscriptionKind.perSession &&
        s.state != SubscriptionState.cancelled &&
        s.paid.isZero &&
        s.discount.isZero &&
        s.subjectIds.any(item.subjectIds.contains))
      s,
]..sort((a, b) => a.startsOn.compareTo(b.startsOn));

enum StartReason { today, unpaidSession, afterCurrent, thisMonth, nextMonth }

typedef SaleStart = ({String date, StartReason reason});

/// The days it makes sense to start on, the best guess first.
List<SaleStart> saleStarts(SaleItem item, StudentAccount account) {
  final today = account.today;
  final current = [
    for (final s in account.subscriptions)
      if (s.kind == item.kind &&
          (s.state == SubscriptionState.live ||
              s.state == SubscriptionState.upcoming) &&
          item.subjectIds.every(s.subjectIds.contains))
        s,
  ];
  if (item.days == null) {
    final (now, next) = (monthStart(today), monthStart(today, 1));
    final starts = [
      (date: now, reason: StartReason.thisMonth),
      (date: next, reason: StartReason.nextMonth),
    ];
    // Each month is sold once.
    bool free(SaleStart s) => !current.any((c) => c.startsOn == s.date);
    return starts.where(free).toList();
  }
  final oldest = _unpaidSessions(item, account)
      .where((s) => s.startsOn.compareTo(today) < 0)
      .where((s) => s.startsOn.compareTo(addDays(today, -31)) >= 0)
      .firstOrNull;
  final lastDay = current.fold(
    '',
    (d, s) => s.endsOn.compareTo(d) > 0 ? s.endsOn : d,
  );
  final next = lastDay.isEmpty ? null : addDays(lastDay, 1);
  final after = next != null && next.compareTo(addDays(today, 60)) <= 0
      ? (date: next, reason: StartReason.afterCurrent)
      : null;
  return [
    if (oldest != null)
      (date: oldest.startsOn, reason: StartReason.unpaidSession),
    // A bundle may run out before its last day, a package does not.
    if (item.kind == SubscriptionKind.package) ?after,
    (date: today, reason: StartReason.today),
    if (item.kind != SubscriptionKind.package) ?after,
  ];
}
