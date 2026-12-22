import 'package:centers_app/core/time/center_time.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Figures with their labels, two in a row; one when the text is large.
class StatGrid extends StatelessWidget {
  const new(this.cells, {super.key});

  /// Label and value.
  final List<(String, String)> cells;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.headlineSmall;
    final wide = MediaQuery.textScalerOf(context).scale(10) > 15;
    return LayoutBuilder(
      builder: (context, box) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (label, value) in cells)
            SizedBox(
              width: wide ? box.maxWidth : (box.maxWidth - 8) / 2,
              child: Card(
                margin: EdgeInsets.zero,
                child: MergeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(value, style: style),
                        ),
                        Text(label),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Says that the figures are old, when they are the ones kept on the phone.
class SavedNote extends StatelessWidget {
  const new(this.saved, {super.key});

  final DateTime? saved;

  @override
  Widget build(BuildContext context) {
    final at = saved;
    if (at == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final time = CenterTime();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Text(
        l10n.savedAt(
          '${time.date(at, l10n.localeName)} ${time.time(at, l10n.localeName)}',
        ),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}
