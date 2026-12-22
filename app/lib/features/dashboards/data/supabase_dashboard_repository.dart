import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/dashboards/domain/dashboard_models.dart';

class SupabaseDashboardRepository implements DashboardRepository {
  const new(this._gateway);

  final SupabaseGateway _gateway;

  @override
  Stream<Result<CenterDashboard>> center(String from, String to) =>
      _gateway.live(
        // One place, so periods looked at once do not pile up on the phone.
        'center-dashboard',
        () async => {
          ...await _gateway.client.rpc<Json>(
            'center_dashboard',
            params: {'p_from': from, 'p_to': to},
          ),
          'period': '$from $to',
        },
        CenterDashboard.fromJson,
        fits: (kept) => kept['period'] == '$from $to',
      );

  @override
  Stream<Result<TeacherDashboard>> teacher() => _gateway.live(
    'teacher-dashboard',
    () => _gateway.client.rpc<Json>('teacher_dashboard'),
    TeacherDashboard.fromJson,
  );
}
