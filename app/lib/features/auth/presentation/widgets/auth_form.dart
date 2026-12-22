import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Scrollable, width-limited page used by every sign-in form. Works with
/// large text scaling and small screens.
class AuthPage extends StatelessWidget {
  const new({
    required this.title,
    required this.children,
    this.leading,
    this.actions,
    this.onRefresh,
    super.key,
  });

  /// Set on home pages: starts at the top and can be pulled to refresh.
  final VoidCallback? onRefresh;
  final String title;
  final List<Widget> children;
  final Widget? leading;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final refresh = onRefresh;
    final page = Align(
      alignment: refresh == null ? Alignment.center : Alignment.topCenter,
      child: SingleChildScrollView(
        physics: refresh == null ? null : const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(title), leading: leading, actions: actions),
      body: SafeArea(
        child: refresh == null
            ? page
            : RefreshIndicator(onRefresh: () async => refresh(), child: page),
      ),
    );
  }
}

/// Password input: hidden by default, no suggestions, no autocorrect, and no
/// copy/paste selection menu, no screenshots (CLAUDE.md §7).
class PasswordField extends StatefulWidget {
  const new({
    required this.controller,
    required this.label,
    this.validator,
    this.textInputAction = TextInputAction.next,
    this.onSubmitted,
    super.key,
  });

  final TextEditingController controller;
  final String label;
  final FormFieldValidator<String>? validator;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SecureScreen(
      child: TextFormField(
        controller: widget.controller,
        obscureText: _hidden,
        enableSuggestions: false,
        autocorrect: false,
        enableInteractiveSelection: false,
        keyboardType: TextInputType.visiblePassword,
        textInputAction: widget.textInputAction,
        onFieldSubmitted: widget.onSubmitted,
        validator: widget.validator,
        decoration: InputDecoration(
          labelText: widget.label,
          suffixIcon: IconButton(
            tooltip: _hidden ? l10n.showPassword : l10n.hidePassword,
            icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
            onPressed: () => setState(() => _hidden = !_hidden),
          ),
        ),
      ),
    );
  }
}

/// Plain text input with the common decoration.
class AuthTextField extends StatelessWidget {
  const new({
    required this.controller,
    required this.label,
    this.validator,
    this.keyboardType,
    this.digitsOnly = false,
    this.textDirection,
    this.autofillHints,
    super.key,
  });

  final TextEditingController controller;
  final String label;
  final FormFieldValidator<String>? validator;
  final TextInputType? keyboardType;
  final bool digitsOnly;

  /// Logins, codes and numbers read left-to-right even in Arabic.
  final TextDirection? textDirection;
  final Iterable<String>? autofillHints;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: digitsOnly ? TextInputType.number : keyboardType,
      inputFormatters: digitsOnly
          ? [FilteringTextInputFormatter.digitsOnly]
          : null,
      textDirection: textDirection,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: autofillHints,
      textInputAction: TextInputAction.next,
      validator: validator,
      decoration: InputDecoration(labelText: label),
    );
  }
}

/// Primary action with a loading state; disabled while busy so a form is
/// never submitted twice.
class SubmitButton extends StatelessWidget {
  const new({
    required this.label,
    required this.busy,
    required this.onPressed,
    super.key,
  });

  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      onPressed: busy ? null : onPressed,
      child: busy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(label),
    );
  }
}

/// Error message for a failed submission, announced by screen readers.
class FailureText extends StatelessWidget {
  const new(this.failure, {super.key});

  final Failure? failure;

  @override
  Widget build(BuildContext context) {
    final f = failure;
    if (f == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Semantics(
        liveRegion: true,
        child: Row(
          children: [
            Icon(Icons.error_outline, color: theme.colorScheme.error),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                failureMessage(AppLocalizations.of(context), f),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Common field validators. Messages are localized; rules mirror the server
/// only as a convenience.
abstract final class AuthValidators {
  static FormFieldValidator<String> required(AppLocalizations l10n) =>
      (v) => (v == null || v.trim().isEmpty) ? l10n.fieldRequired : null;

  static final _username = RegExp(r'^[a-z0-9._-]{4,32}$');

  static FormFieldValidator<String> username(AppLocalizations l10n) => (v) {
    final value = (v ?? '').trim().toLowerCase();
    if (value.isEmpty) return l10n.fieldRequired;
    return _username.hasMatch(value) ? null : l10n.usernameRule;
  };

  static final _phone = RegExp(r'^\+?[0-9]{8,15}$');

  static FormFieldValidator<String> phone(AppLocalizations l10n) => (v) {
    final value = (v ?? '').trim();
    if (value.isEmpty) return l10n.fieldRequired;
    return _phone.hasMatch(value) ? null : l10n.phoneRule;
  };
}
