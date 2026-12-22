import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/students/domain/student_repository.dart';
import 'package:centers_app/features/students/presentation/student_forms.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Prints many cards, ten on a sheet.
class CardsScreen extends ConsumerStatefulWidget {
  const new({super.key});

  /// More than this in one file is slow to build and to print.
  static const max = 300;

  @override
  ConsumerState<CardsScreen> createState() => _CardsScreenState();
}

class _CardsScreenState extends ConsumerState<CardsScreen> {
  final _form = GlobalKey<FormState>();
  String _from = '';
  String _to = '';
  String? _subject;
  bool _notActivatedOnly = true;
  bool _newCodes = true;
  bool _busy = false;

  /// Kept after printing: the codes on them cannot be made again.
  List<StudentCard> _cards = const [];
  bool _more = false;

  Future<void> _prepare() async {
    if (!_form.currentState!.validate()) return;
    final l10n = AppLocalizations.of(context);
    if (_newCodes) {
      final sure = await confirmAction(
        context,
        title: l10n.newCodeTitle,
        body: l10n.newCodesBody,
        action: l10n.continueAction,
      );
      if (!sure || !mounted) return;
    }
    setState(() {
      _busy = true;
      _cards = const [];
      _more = false;
    });
    final filter = CardFilter(
      from: int.tryParse(_from.trim()),
      to: int.tryParse(_to.trim()),
      subjectId: _subject,
      notActivatedOnly: _notActivatedOnly,
      newCodes: _newCodes,
    );
    final cards = <StudentCard>[];
    Result<List<StudentCard>>? last;
    while (cards.length < CardsScreen.max) {
      last = await ref
          .read(studentRepositoryProvider)
          .cards(filter, after: cards.lastOrNull?.number);
      if (!mounted) return;
      if (last case Ok(:final value)) {
        cards.addAll(value);
        if (value.length < StudentRepository.pageSize) break;
      } else {
        break;
      }
    }
    setState(() {
      _busy = false;
      _cards = cards;
      // Whatever arrived can be printed; the rest continues from there.
      _more = last is Err || cards.length >= CardsScreen.max;
    });
    if (last is Err<List<StudentCard>>) {
      reportResult(context, last, '');
    } else if (cards.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noStudents)));
    } else {
      await _print();
    }
  }

  Future<void> _print() async {
    setState(() => _busy = true);
    await outputCards(context, ref, _cards);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final subjects = loadedOrEmpty(ref.watch(subjectsProvider));
    String? number(String? v) => (v ?? '').trim().isEmpty
        ? null
        : FormRules.number(l10n, 1, 999999999)(v);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.printCards)),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(l10n.printCardsHint),
              const SizedBox(height: 16),
              SubjectPicker(
                subjects: subjects,
                emptyLabel: l10n.allSubjects,
                withGroups: false,
                onChanged: (v) => _subject = v?.subjectId,
              ),
              const SizedBox(height: 12),
              FormInput(
                label: l10n.fromNumber,
                numeric: true,
                validator: number,
                onChanged: (v) => _from = v,
              ),
              const SizedBox(height: 12),
              FormInput(
                label: l10n.toNumber,
                numeric: true,
                validator: number,
                onChanged: (v) => _to = v,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.notActivatedOnly),
                value: _notActivatedOnly,
                onChanged: (v) => setState(() => _notActivatedOnly = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.withNewCodes),
                subtitle: Text(l10n.withNewCodesHint),
                value: _newCodes,
                onChanged: (v) => setState(() => _newCodes = v),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy ? null : _prepare,
                icon: const Icon(Icons.print),
                label: Text(l10n.prepareCards),
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: LinearProgressIndicator(),
                ),
              if (_cards.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(l10n.cardsReady(_cards.length)),
                if (_more) Text(l10n.cardsMore(_cards.last.number + 1)),
                OutlinedButton(
                  onPressed: _busy ? null : _print,
                  child: Text(l10n.printAgain),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
