import 'package:aman_drive/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Welcome screen opens sign-in for either role', (tester) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('AMAN DRIVE'), findsOneWidget);
    expect(find.text('Choose how you want to continue'), findsOneWidget);
    expect(find.text('Continue as Customer'), findsOneWidget);
    expect(find.text('Continue as Driver'), findsOneWidget);

    for (final role in ['Customer', 'Driver']) {
      final roleButton = find.text('Continue as $role');
      await tester.ensureVisible(roleButton);
      await tester.tap(roleButton);
      await tester.pumpAndSettle();

      expect(find.text('$role sign in'), findsOneWidget);
      expect(find.text('Mobile number'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });
}
