import 'package:centers_app/core/credentials.dart';
import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/failure_message.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Asks before an action and says exactly what will happen (CLAUDE.md §11).
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppLocalizations.of(context).cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Copies a code and says so.
Future<void> copyText(BuildContext context, String text) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  await Clipboard.setData(ClipboardData(text: text));
  messenger
    ..removeCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(l10n.copied)));
}

/// Shows [done] or the failure in a snack bar; true when it worked. [conflict]
/// and [forbidden] say why, where the general message would not help.
bool reportResult(
  BuildContext context,
  Result<void> result,
  String done, {
  String? conflict,
  String? forbidden,
}) {
  final l10n = AppLocalizations.of(context);
  final text = switch (result) {
    Ok() => done,
    Err(failure: ConflictFailure()) when conflict != null => conflict,
    Err(failure: UnauthorizedFailure()) when forbidden != null => forbidden,
    Err(:final failure) => failureMessage(l10n, failure),
  };
  // The latest result matters; an older one must not make it wait.
  final ok = result is Ok;
  if (ok) HapticFeedback.lightImpact().ignore();
  ScaffoldMessenger.of(context)
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Row(
          spacing: 12,
          children: [
            Icon(
              ok ? Icons.check_circle_rounded : Icons.error_rounded,
              color: AppColors.accent,
            ),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  return ok;
}

/// Login details, shown this one time only.
Future<void> showCredentials(BuildContext context, NewCredentials c) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        final l10n = AppLocalizations.of(context);
        final code = c.centerCode;
        return SecureScreen(
          child: AlertDialog(
            title: Text(l10n.credentialsTitle),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l10n.credentialsOnce),
                  const SizedBox(height: 16),
                  if (code != null) _CopyLine(l10n.centerCodeLabel, code),
                  _CopyLine(l10n.usernameLabel, c.login),
                  _CopyLine(l10n.temporaryPasswordLabel, c.password),
                ],
              ),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.credentialsSaved),
              ),
            ],
          ),
        );
      },
    );

class _CopyLine extends StatelessWidget {
  const new(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.bodySmall),
              Text(
                value,
                textDirection: TextDirection.ltr,
                style: theme.textTheme.titleMedium,
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: AppLocalizations.of(context).copy,
          icon: const Icon(Icons.copy),
          onPressed: () => Clipboard.setData(ClipboardData(text: value)),
        ),
      ],
    );
  }
}

/// Reset password and disable/enable for one login.
class AccountActions extends StatelessWidget {
  const new({
    required this.reset,
    required this.setDisabled,
    required this.name,
    required this.login,
    required this.disabled,
    required this.onChanged,
    this.forbidden,
    super.key,
  });

  /// Returns the temporary password.
  final Future<Result<String>> Function() reset;
  final Future<Result<void>> Function({required bool disabled}) setDisabled;

  /// Shown when the server refuses the change.
  final String? forbidden;
  final String name;
  final String login;
  final bool disabled;
  final VoidCallback onChanged;

  Future<void> _reset(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirmAction(
      context,
      title: l10n.resetPassword,
      body: l10n.resetPasswordBody(name),
      action: l10n.resetPassword,
    );
    if (!sure || !context.mounted) return;
    final result = await reset();
    if (!context.mounted) return;
    switch (result) {
      case Ok(:final value):
        await showCredentials(
          context,
          NewCredentials(login: login, password: value),
        );
      case Err():
        reportResult(context, result, '');
    }
  }

  Future<void> _toggle(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    if (!disabled) {
      final sure = await confirmAction(
        context,
        title: l10n.disableAccount,
        body: l10n.disableAccountBody(name),
        action: l10n.disableAccount,
      );
      if (!sure || !context.mounted) return;
    }
    final result = await setDisabled(disabled: !disabled);
    if (!context.mounted) return;
    if (reportResult(context, result, l10n.saved, forbidden: forbidden)) {
      onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PopupMenuButton<VoidCallback>(
      tooltip: l10n.accountActions(name),
      onSelected: (run) => run(),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: () => _reset(context),
          child: Text(l10n.resetPassword),
        ),
        PopupMenuItem(
          value: () => _toggle(context),
          child: Text(disabled ? l10n.enableAccount : l10n.disableAccount),
        ),
      ],
    );
  }
}

/// "Suspended" / "disabled" mark: icon and text, never color alone.
class StatusMark extends StatelessWidget {
  const new(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(Icons.block, size: 16, color: colors.error),
        Text(text, style: TextStyle(color: colors.error)),
      ],
    );
  }
}

class SectionTitle extends StatelessWidget {
  const new(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
    child: Row(
      spacing: 10,
      children: [
        Container(
          width: 4,
          height: 18,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.secondary,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.titleMedium),
        ),
      ],
    ),
  );
}

/// Label and value on one line.
class InfoTile extends StatelessWidget {
  const new(this.label, this.value, {this.ltr = false, super.key});

  final String label;
  final String value;
  final bool ltr;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(label),
    trailing: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * .55,
      ),
      child: Text(
        value,
        textDirection: ltr ? TextDirection.ltr : null,
        textAlign: TextAlign.end,
        style: Theme.of(context).textTheme.titleMedium,
      ),
    ),
  );
}
