import 'package:aman_drive/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Welcome opens separate admin credentials form', (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.pump(const Duration(seconds: 1));
    final admin = find.text('Admin sign-in');
    await tester.ensureVisible(admin);
    await tester.tap(admin);
    await tester.pumpAndSettle();
    expect(find.text('Admin email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Authenticator code'), findsOneWidget);
    expect(find.text('Mobile number'), findsNothing);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your email.'), findsOneWidget);
    expect(find.text('Enter your password.'), findsOneWidget);
    expect(find.text('Enter the six-digit code.'), findsOneWidget);
  });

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
