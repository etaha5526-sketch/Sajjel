import 'package:centers_app/core/config/app_branding.dart';
import 'package:centers_app/core/widgets/async_result_view.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The privacy policy or the terms, from a text file inside the app so that it
/// opens without internet. A line that starts with "# " is a heading.
class LegalScreen extends StatefulWidget {
  const new({required this.title, required this.file, super.key});

  final String title;
  final String file;

  @override
  State<LegalScreen> createState() => _LegalScreenState();
}

class _LegalScreenState extends State<LegalScreen> {
  late final Future<String> _text = rootBundle.loadString(
    'assets/legal/${widget.file}.txt',
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: FutureBuilder(
          future: _text,
          builder: (context, text) => switch (text.data) {
            null when text.hasError => const EmptyView(),
            null => const Center(child: CircularProgressIndicator()),
            final data => ListView(
              padding: const EdgeInsets.all(24),
              children: [
                for (final line
                    in data.replaceAll('{app}', AppBranding.nameAr).split('\n'))
                  if (line.startsWith('# '))
                    Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 4),
                      child: Semantics(
                        header: true,
                        child: Text(
                          line.substring(2),
                          style: theme.titleMedium,
                        ),
                      ),
                    )
                  else if (line.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        line.replaceFirst(RegExp('^- '), '• '),
                        style: theme.bodyLarge,
                      ),
                    ),
              ],
            ),
          },
        ),
      ),
    );
  }
}
