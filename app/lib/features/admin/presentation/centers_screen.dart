import 'dart:async';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/widgets/paged_list.dart';
import 'package:centers_app/features/admin/admin_router.dart';
import 'package:centers_app/features/admin/domain/admin_models.dart';
import 'package:centers_app/features/admin/domain/admin_repository.dart';
import 'package:centers_app/features/admin/presentation/admin_providers.dart';
import 'package:centers_app/features/admin/presentation/admin_widgets.dart';
import 'package:centers_app/features/auth/presentation/widgets/auth_form.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class CentersScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<CentersScreen> createState() => _CentersScreenState();
}

class _CentersScreenState extends ConsumerState<CentersScreen> {
  String _search = '';
  int _round = 0;

  Future<void> _open(String route) async {
    await context.push(route);
    if (mounted) setState(() => _round++);
  }

  Future<void> _create() async {
    final id = await context.push<String>(AdminRoutes.newCenter);
    if (id != null && mounted) await _open(AdminRoutes.center(id));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.adminCenters)),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: Text(l10n.createCenter),
        onPressed: _create,
      ),
      body: Column(
        children: [
          SearchField(
            label: l10n.searchCenters,
            onChanged: (text) => setState(() => _search = text),
          ),
          Expanded(
            child: PagedList<CenterRow>(
              key: ValueKey((_search, _round)),
              pageSize: AdminRepository.pageSize,
              emptyMessage: l10n.noCenters,
              load: (after) => ref
                  .read(adminRepositoryProvider)
                  .centers(search: _search, after: after),
              itemBuilder: (context, c) => ListTile(
                title: Text(c.name),
                subtitle: Text(l10n.centerLine(c.code, c.students)),
                trailing: c.suspended
                    ? StatusMark(l10n.suspended)
                    : const Icon(Icons.chevron_right),
                onTap: () => _open(AdminRoutes.center(c.id)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Creates the center and its owner login, shows the login once, then returns
/// the new center's id.
class CreateCenterScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<CreateCenterScreen> createState() => _CreateCenterState();
}

class _CreateCenterState extends ConsumerState<CreateCenterScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _owner = TextEditingController();
  final _username = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  Failure? _failure;

  static final _codeRule = RegExp(r'^[a-zA-Z0-9]{4,12}$');

  @override
  void dispose() {
    for (final c in [_name, _owner, _username, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final code = _code.text.trim();
    final result = await ref
        .read(adminRepositoryProvider)
        .createCenter(
          name: _name.text,
          ownerName: _owner.text,
          ownerUsername: _username.text.toLowerCase(),
          code: code.isEmpty ? null : code,
        );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result case Err(:final failure)) _failure = failure;
    });
    if (result case Ok(:final value)) {
      await showCredentials(context, value.credentials);
      if (mounted) context.pop(value.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    String? name(String? v) =>
        (v ?? '').trim().length < 2 ? l10n.nameTooShort : null;
    return AuthPage(
      title: l10n.createCenter,
      children: [
        Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              AuthTextField(
                controller: _name,
                label: l10n.centerNameLabel,
                validator: name,
              ),
              AuthTextField(
                controller: _owner,
                label: l10n.ownerNameLabel,
                validator: name,
              ),
              AuthTextField(
                controller: _username,
                label: l10n.ownerUsernameLabel,
                textDirection: TextDirection.ltr,
                validator: AuthValidators.username(l10n),
              ),
              AuthTextField(
                controller: _code,
                label: l10n.centerCodeOptional,
                textDirection: TextDirection.ltr,
                validator: (v) {
                  final value = (v ?? '').trim();
                  return value.isEmpty || _codeRule.hasMatch(value)
                      ? null
                      : l10n.centerCodeRule;
                },
              ),
              Text(l10n.createCenterHint),
              FailureText(_failure),
              SubmitButton(
                label: l10n.createCenter,
                busy: _busy,
                onPressed: _submit,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
