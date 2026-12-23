import 'package:centers_app/core/phone.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/core/security/platform_security.dart';
import 'package:centers_app/core/widgets/actions.dart';
import 'package:centers_app/core/widgets/form_dialog.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/catalog/presentation/catalog_providers.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:centers_app/features/students/domain/student_repository.dart';
import 'package:centers_app/features/students/presentation/student_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

String? _orNull(String text) => text.trim().isEmpty ? null : text.trim();

FormFieldValidator<String> _phone(
  AppLocalizations l10n, {
  bool optional = false,
}) => (v) {
  final text = (v ?? '').trim();
  if (text.isEmpty) return optional ? null : l10n.fieldRequired;
  return Phone.tryParse(text) == null ? l10n.phoneRule : null;
};

String relationLabel(AppLocalizations l10n, GuardianRelation r) => switch (r) {
  GuardianRelation.father => l10n.relationFather,
  GuardianRelation.mother => l10n.relationMother,
  GuardianRelation.other => l10n.relationOther,
};

String _methodLabel(AppLocalizations l10n, ConsentMethod m) => switch (m) {
  ConsentMethod.paper => l10n.consentPaper,
  ConsentMethod.verbal => l10n.consentVerbal,
  ConsentMethod.messageReply => l10n.consentReply,
};

/// A list to choose one value from.
class _Pick<T> extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.validator,
    super.key,
  });

  final String label;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  final FormFieldValidator<T>? validator;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<T>(
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final (v, text) in options)
        DropdownMenuItem(value: v, child: Text(text)),
    ],
    validator: validator,
    onChanged: (v) => onChanged(v as T),
  );
}

/// Subject, then its group when it has any. [emptyLabel] names "no subject".
class SubjectPicker extends StatefulWidget {
  const new({
    required this.subjects,
    required this.emptyLabel,
    required this.onChanged,
    this.withGroups = true,
    this.required = false,
    super.key,
  });

  final List<Subject> subjects;
  final String emptyLabel;
  final ValueChanged<SubjectChoice?> onChanged;
  final bool withGroups;
  final bool required;

  @override
  State<SubjectPicker> createState() => _SubjectPickerState();
}

class _SubjectPickerState extends State<SubjectPicker> {
  Subject? _subject;
  String? _group;

  void _report() {
    final id = _subject?.id;
    widget.onChanged(id == null ? null : (subjectId: id, groupId: _group));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final subject = _subject;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        _Pick<Subject?>(
          label: l10n.subjectNameLabel,
          value: subject,
          options: [
            (null, widget.emptyLabel),
            for (final s in widget.subjects) (s, s.title),
          ],
          validator: (v) =>
              widget.required && v == null ? l10n.fieldRequired : null,
          onChanged: (s) {
            setState(() {
              _subject = s;
              _group = null;
            });
            _report();
          },
        ),
        if (widget.withGroups && subject != null && subject.groups.isNotEmpty)
          _Pick<String?>(
            key: ValueKey(subject.id),
            label: l10n.groupLabel,
            value: _group,
            options: [
              (null, l10n.chooseGroup),
              for (final g in subject.groups) (g.id, g.name),
            ],
            // Absence is counted per group, so a student needs one.
            validator: (v) => v == null ? l10n.fieldRequired : null,
            onChanged: (g) {
              _group = g;
              _report();
            },
          ),
      ],
    );
  }
}

/// Registers a student, then shows his number and activation code once.
Future<void> registerStudent(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final subjects = loadedOrEmpty(
    AsyncData(await ref.read(subjectsProvider.future)),
  );
  if (!context.mounted) return;
  var name = '';
  var grade = '';
  var phone = '';
  var number = '';
  var notes = '';
  var guardian = '';
  var guardianPhone = '';
  var relation = GuardianRelation.father;
  ConsentMethod? consent;
  SubjectChoice? subject;
  final saved = await showFormDialog<RegisteredStudent>(
    context,
    title: l10n.addStudent,
    conflict: l10n.studentNumberTaken,
    fields: (update) => [
      FormInput(
        label: l10n.fullNameLabel,
        validator: FormRules.length(l10n),
        onChanged: (v) => name = v,
      ),
      FormInput(label: l10n.gradeOptional, onChanged: (v) => grade = v),
      FormInput(
        label: l10n.studentPhoneOptional,
        numeric: true,
        validator: _phone(l10n, optional: true),
        onChanged: (v) => phone = v,
      ),
      SubjectPicker(
        subjects: subjects,
        emptyLabel: l10n.subjectLater,
        onChanged: (v) => subject = v,
      ),
      FormInput(
        label: l10n.guardianNameOptional,
        validator: (v) =>
            (v ?? '').trim().isEmpty && guardianPhone.trim().isNotEmpty
            ? l10n.fieldRequired
            : null,
        onChanged: (v) => guardian = v,
      ),
      FormInput(
        label: l10n.guardianPhoneLabel,
        numeric: true,
        validator: (v) =>
            _phone(l10n, optional: guardian.trim().isEmpty).call(v),
        onChanged: (v) => guardianPhone = v,
      ),
      _Pick<GuardianRelation>(
        label: l10n.relationLabel,
        value: relation,
        options: [
          for (final r in GuardianRelation.values) (r, relationLabel(l10n, r)),
        ],
        onChanged: (v) => relation = v,
      ),
      _Pick<ConsentMethod?>(
        label: l10n.whatsappConsentLabel,
        value: consent,
        options: [
          (null, l10n.consentNone),
          for (final m in [ConsentMethod.paper, ConsentMethod.verbal])
            (m, _methodLabel(l10n, m)),
        ],
        onChanged: (v) => consent = v,
      ),
      FormInput(
        label: l10n.notesOptional,
        helper: l10n.notesHint,
        validator: (v) =>
            (v ?? '').trim().length > 500 ? l10n.notesTooLong : null,
        onChanged: (v) => notes = v,
      ),
      FormInput(
        label: l10n.studentNumberOptional,
        helper: l10n.studentNumberHint,
        numeric: true,
        validator: (v) => (v ?? '').trim().isEmpty
            ? null
            : FormRules.number(l10n, 1, 999999999)(v),
        onChanged: (v) => number = v,
      ),
    ],
    save: () => ref
        .read(studentRepositoryProvider)
        .register(
          (
            name: name.trim(),
            grade: _orNull(grade),
            phone: Phone.tryParse(phone),
            notes: _orNull(notes),
          ),
          number: int.tryParse(number.trim()),
          guardian: guardian.trim().isEmpty
              ? null
              : (
                  name: guardian.trim(),
                  phone: Phone.tryParse(guardianPhone)!,
                  relation: relation,
                  isPrimary: true,
                ),
          whatsappConsent: guardian.trim().isEmpty ? null : consent,
          subjects: [?subject],
        ),
  );
  if (saved == null || !context.mounted) return;
  studentChanged(ref);
  await showNewCard(context, ref, saved.value.card);
}

/// The number and code of a new card, with print and send. The code is not
/// stored anywhere readable, so it cannot be shown again.
Future<void> showNewCard(
  BuildContext context,
  WidgetRef ref,
  StudentCard card,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (context) {
    final l10n = AppLocalizations.of(context);
    final code = card.activationCode;
    return SecureScreen(
      child: AlertDialog(
        title: Text(card.name),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Text(l10n.studentNumberLabel),
            Text(
              '${card.number}',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.displaySmall,
            ),
            if (code != null) ...[
              Text(l10n.activationCodeLabel),
              Text(
                code,
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              Text(l10n.activationCodeOnce),
            ],
            OutlinedButton.icon(
              onPressed: () => outputCards(context, ref, [card]),
              icon: const Icon(Icons.print),
              label: Text(l10n.printCard),
            ),
            OutlinedButton.icon(
              onPressed: () => outputCards(context, ref, [card], share: true),
              icon: const Icon(Icons.share),
              label: Text(l10n.shareCard),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.done),
          ),
        ],
      ),
    );
  },
);

/// Prints or sends [cards]; false when the phone could not.
Future<bool> outputCards(
  BuildContext context,
  WidgetRef ref,
  List<StudentCard> cards, {
  bool share = false,
}) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final files = ref.read(studentFilesProvider);
  try {
    final texts = await cardTexts(ref, l10n);
    if (texts == null) throw StateError('center not loaded');
    await files.cards(cards, texts, share: share);
    return true;
  } on Object {
    messenger.showSnackBar(SnackBar(content: Text(l10n.printFailed)));
    return false;
  }
}

Future<void> editStudent(
  BuildContext context,
  WidgetRef ref,
  StudentDetails s,
) async {
  final l10n = AppLocalizations.of(context);
  var name = s.name;
  var grade = s.grade ?? '';
  var phone = s.phone ?? '';
  var notes = s.notes ?? '';
  final saved = await showFormDialog<void>(
    context,
    title: l10n.editStudent,
    fields: (_) => [
      FormInput(
        label: l10n.fullNameLabel,
        initial: name,
        validator: FormRules.length(l10n),
        onChanged: (v) => name = v,
      ),
      FormInput(
        label: l10n.gradeOptional,
        initial: grade,
        onChanged: (v) => grade = v,
      ),
      FormInput(
        label: l10n.studentPhoneOptional,
        initial: phone,
        numeric: true,
        validator: _phone(l10n, optional: true),
        onChanged: (v) => phone = v,
      ),
      FormInput(
        label: l10n.notesOptional,
        helper: l10n.notesHint,
        initial: notes,
        validator: (v) =>
            (v ?? '').trim().length > 500 ? l10n.notesTooLong : null,
        onChanged: (v) => notes = v,
      ),
    ],
    save: () => ref.read(studentRepositoryProvider).update(s.id, (
      name: name.trim(),
      grade: _orNull(grade),
      phone: Phone.tryParse(phone),
      notes: _orNull(notes),
    )),
  );
  if (saved != null) studentChanged(ref, s.id);
}

Future<void> editGuardian(
  BuildContext context,
  WidgetRef ref,
  StudentDetails s, [
  Guardian? g,
]) async {
  final l10n = AppLocalizations.of(context);
  var name = g?.name ?? '';
  var phone = g?.phone ?? '';
  var relation = g?.relation ?? GuardianRelation.father;
  var primary = g?.isPrimary ?? s.guardians.isEmpty;
  final saved = await showFormDialog<void>(
    context,
    title: g == null ? l10n.addGuardian : l10n.editGuardian,
    conflict: l10n.guardianExists,
    fields: (update) => [
      FormInput(
        label: l10n.fullNameLabel,
        initial: name,
        validator: FormRules.length(l10n),
        onChanged: (v) => name = v,
      ),
      FormInput(
        label: l10n.phoneLabel,
        initial: phone,
        numeric: true,
        validator: _phone(l10n),
        onChanged: (v) => phone = v,
      ),
      _Pick<GuardianRelation>(
        label: l10n.relationLabel,
        value: relation,
        options: [
          for (final r in GuardianRelation.values) (r, relationLabel(l10n, r)),
        ],
        onChanged: (v) => relation = v,
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(l10n.primaryGuardian),
        subtitle: Text(l10n.primaryGuardianHint),
        value: primary,
        onChanged: (v) => update(() => primary = v),
      ),
      if (g != null && g.whatsapp) Text(l10n.newPhoneNeedsConsent),
    ],
    save: () => ref.read(studentRepositoryProvider).saveGuardian(s.id, (
      name: name.trim(),
      phone: Phone.tryParse(phone)!,
      relation: relation,
      isPrimary: primary,
    ), id: g?.id),
  );
  if (saved != null) studentChanged(ref, s.id);
}

/// Records that the guardian agreed to messages or calls, or stopped them.
Future<void> changeConsent(
  BuildContext context,
  WidgetRef ref,
  StudentDetails s,
  Guardian g, [
  ConsentChannel channel = ConsentChannel.whatsapp,
]) async {
  final l10n = AppLocalizations.of(context);
  final agreed = g.agreed(channel);
  final calls = channel == ConsentChannel.aiCall;
  final allow = calls ? l10n.allowAiCall : l10n.allowWhatsapp;
  final stop = calls ? l10n.stopAiCall : l10n.stopWhatsapp;
  var method = agreed ? ConsentMethod.verbal : ConsentMethod.paper;
  final saved = await showFormDialog<void>(
    context,
    title: agreed ? stop : allow,
    action: agreed ? stop : l10n.save,
    fields: (_) => [
      if (!agreed)
        Text(l10n.allowWhatsappBody(g.name))
      else if (!calls)
        Text(l10n.stopWhatsappBody),
      _Pick<ConsentMethod>(
        label: l10n.consentMethodLabel,
        value: method,
        options: [
          for (final m in ConsentMethod.values) (m, _methodLabel(l10n, m)),
        ],
        onChanged: (v) => method = v,
      ),
    ],
    save: () => ref
        .read(studentRepositoryProvider)
        .setConsent(g.id, channel, granted: !agreed, method: method),
  );
  if (saved != null) studentChanged(ref, s.id);
}

/// Adds a subject, or moves [current] to another group.
Future<void> enrollStudent(
  BuildContext context,
  WidgetRef ref,
  StudentDetails s, [
  Enrollment? current,
]) async {
  final l10n = AppLocalizations.of(context);
  final loaded = await ref.read(subjectsProvider.future);
  if (!context.mounted) return;
  if (loaded case Err()) {
    reportResult(context, loaded, '');
    return;
  }
  final all = loadedOrEmpty(AsyncData(loaded));
  SubjectChoice? choice;
  final List<Widget> fields;
  if (current == null) {
    final taken = {for (final e in s.enrollments) e.subjectId};
    final free = [
      for (final x in all)
        if (!taken.contains(x.id)) x,
    ];
    if (free.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noSubjectsLeft)));
      return;
    }
    fields = [
      SubjectPicker(
        subjects: free,
        emptyLabel: l10n.chooseSubject,
        required: true,
        onChanged: (v) => choice = v,
      ),
    ];
  } else {
    final groups =
        all.where((x) => x.id == current.subjectId).firstOrNull?.groups ?? [];
    if (groups.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noGroups)));
      return;
    }
    fields = [
      _Pick<String?>(
        label: l10n.groupLabel,
        value: groups.any((g) => g.id == current.groupId)
            ? current.groupId
            : null,
        options: [
          (null, l10n.chooseGroup),
          for (final g in groups) (g.id, g.name),
        ],
        validator: (v) => v == null ? l10n.fieldRequired : null,
        onChanged: (g) => choice = (subjectId: current.subjectId, groupId: g),
      ),
    ];
    choice = (subjectId: current.subjectId, groupId: current.groupId);
  }
  final saved = await showFormDialog<void>(
    context,
    title: current == null ? l10n.enrollTitle : l10n.moveGroup,
    fields: (_) => fields,
    save: () => ref.read(studentRepositoryProvider).enroll(s.id, choice!),
  );
  if (saved != null) studentChanged(ref, s.id);
}
