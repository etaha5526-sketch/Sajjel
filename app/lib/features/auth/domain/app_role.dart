/// Account kinds (CLAUDE.md §5). Values match the database enum `app_role`.
enum AppRole {
  platformAdmin('platform_admin'),
  centerOwner('center_owner'),
  centerStaff('center_staff'),
  teacher('teacher'),
  student('student');

  new(this.wire);

  final String wire;

  static AppRole? tryParse(String? value) {
    for (final r in values) {
      if (r.wire == value) return r;
    }
    return null;
  }
}
