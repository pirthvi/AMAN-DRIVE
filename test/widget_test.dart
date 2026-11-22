import 'package:aman_drive/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Welcome screen opens sign-in for either role', (tester) async {
    await tester.pumpWidget(const MyApp());

    final splashLogo = tester.widget<Image>(find.byType(Image));
    expect(
      (splashLogo.image as AssetImage).assetName,
      'assets/images/aman_drive_logo.png',
    );
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      Colors.black,
    );

    await tester.pump(const Duration(seconds: 1));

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
