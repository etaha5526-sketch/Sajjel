import 'package:centers_app/app/startup_error_app.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a failed start says so with a code', (tester) async {
    await tester.pumpWidget(const StartupErrorApp(code: 'CONFIG'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CONFIG'), findsOneWidget);
  });
}
