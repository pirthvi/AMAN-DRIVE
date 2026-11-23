import 'package:aman_drive/admin_pricing_screen.dart';
import 'package:aman_drive/ride_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _PricingApi extends RideApi {
  _PricingApi() : super('test');
  Map<String, Object?>? saved;

  @override
  Future<Map<String, dynamic>?> pricingRule(
    String mode,
    String vehicle, {
    Map<String, Object?>? update,
  }) async {
    if (update != null) saved = update;
    return {
      'id': update == null ? 4 : 5,
      'base_paisa': 12550,
      'per_kilometer_paisa': 2500,
      'minimum_paisa': 0,
      'fuel_liters_per_100_km': '5.1234',
      'fuel_paisa_per_liter': 20000,
      'maintenance_paisa_per_km': 0,
      'tyres_paisa_per_km': 0,
      'depreciation_paisa_per_km': 0,
      'earnings_paisa_per_hour': 30000,
      'pickup_allowance_meters': 0,
      'pickup_allowance_seconds': 0,
      ...?update,
    };
  }
}

void main() {
  testWidgets('Admin confirms exact paisa values and the loaded revision', (
    tester,
  ) async {
    final api = _PricingApi();
    await tester.pumpWidget(MaterialApp(home: AdminPricingScreen(api: api)));
    await tester.pumpAndSettle();

    final base = find.widgetWithText(TextFormField, 'Base fare (PKR)');
    expect(find.text('125.50'), findsOneWidget);
    await tester.enterText(base, '151.09');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();

    final review = find.text('Review changes');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(api.saved, isNull);
    await tester.tap(find.text('Apply rates'));
    await tester.pumpAndSettle();

    expect(api.saved?['expected_rule_id'], 4);
    expect(api.saved?['base_paisa'], 15109);
    expect(api.saved?['fuel_liters_per_100_km'], '5.1234');
    expect(find.text('Rates saved.'), findsOneWidget);
  });
}
