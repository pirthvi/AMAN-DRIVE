import 'package:aman_drive/pickup_location.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Pickup adjustment changes the point only on confirmation', (
    tester,
  ) async {
    const initial = (latitude: 25.33, longitude: 69.73);
    PickupPoint? selected = initial;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PickupLocation(
            point: initial,
            onChanged: (point) => selected = point,
          ),
        ),
      ),
    );

    for (final action in ['Cancel', 'Use this point']) {
      await tester.tap(find.text('Adjust point'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move north'));
      await tester.pumpAndSettle();
      expect(find.text('25.33010, 69.73000'), findsOneWidget);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(
        selected?.latitude,
        closeTo(action == 'Cancel' ? 25.33 : 25.3301, 1e-7),
      );
    }

    await tester.tap(find.text('Remove point'));
    expect(selected, isNull);
  });
}
