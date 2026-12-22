/// Login details shown once after creating a center or resetting a password.
final class NewCredentials {
  const new({required this.login, required this.password, this.centerCode});

  final String login;
  final String password;
  final String? centerCode;
}
