import 'package:aman_drive/admin_pricing_screen.dart';
import 'package:aman_drive/ride_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _PricingApi extends RideApi {
  _PricingApi() : super('test');
  Map<String, Object?>? saved;

  Map<String, Object?>? returnUpdate;
  String? vehicleRequested;

  @override
  Future<List<Map<String, dynamic>>> returnRules(String vehicle) async {
    vehicleRequested = vehicle;
    return [
      {
        'id': 12,
        'route_key': 'town-a-to-town-b',
        'origin': {'south': 25.2, 'north': 25.4, 'west': 69.1, 'east': 69.3},
        'destination': {
          'south': 24.9,
          'north': 25.1,
          'west': 68.8,
          'east': 69.0,
        },
        'empty_return_meters': 20000,
        'empty_return_seconds': 1800,
        'return_passenger_probability': 0.3,
        'return_cost_factor': '0.5',
      },
    ];
  }

  @override
  Future<void> saveReturnRule(
    String vehicle,
    Map<String, Object?> update,
  ) async {
    expect(vehicle, vehicleRequested);
    returnUpdate = update;
  }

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
  testWidgets('Edits a vehicle return rule with confirmation', (tester) async {
    final api = _PricingApi();
    await tester.pumpWidget(MaterialApp(home: AdminPricingScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Manage return costs'), findsNothing);
    await tester.tap(find.text('Local City'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('City to City').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage return costs'));
    await tester.pumpAndSettle();
    expect(api.vehicleRequested, 'bike');
    await tester.tap(find.text('town-a-to-town-b'));
    await tester.pumpAndSettle();

    final percent = find.widgetWithText(
      TextFormField,
      'Chance of finding a return passenger (%)',
    );
    await tester.ensureVisible(percent);
    expect(find.text('30.00'), findsOneWidget);
    await tester.enterText(percent, '37.25');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final review = find.text('Review rule');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(api.returnUpdate, isNull);
    await tester.tap(find.text('Apply rule'));
    await tester.pumpAndSettle();
    expect(api.returnUpdate?['expected_rule_id'], 12);
    expect(api.returnUpdate?['return_passenger_probability'], '0.3725');
    expect(api.returnUpdate?['return_cost_factor'], '0.5000');
    expect(api.returnUpdate?['origin'], containsPair('south', '25.2'));
    expect(find.text('town-a-to-town-b'), findsOneWidget);
  });

  testWidgets('Admin confirms exact paisa values and the loaded revision', (
    tester,
  ) async {
    final api = _PricingApi();
    await tester.pumpWidget(MaterialApp(home: AdminPricingScreen(api: api)));
    await tester.pumpAndSettle();

    final base = find.widgetWithText(TextFormField, 'Base fare (PKR)');
    expect(find.text('125.50'), findsOneWidget);
    await tester.enterText(base, '151.09');
    final commission = find.widgetWithText(
      TextFormField,
      'Platform commission (%)',
    );
    await tester.ensureVisible(commission);
    expect(find.text('10.00'), findsOneWidget);
    await tester.enterText(commission, '12.35');
    final waiting = find.widgetWithText(
      TextFormField,
      'Waiting rate per minute (PKR)',
    );
    await tester.ensureVisible(waiting);
    await tester.enterText(waiting, '12.50');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();

    final review = find.text('Review changes');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(api.saved, isNull);
    await tester.tap(find.text('Apply rates'));
    await tester.pumpAndSettle();

    expect(api.saved?['commission_bps'], 1235);
    expect(api.saved?['waiting_paisa_per_minute'], 1250);
    expect(api.saved?['expected_rule_id'], 4);
    expect(api.saved?['base_paisa'], 15109);
    expect(api.saved?['fuel_liters_per_100_km'], '5.1234');
    expect(find.text('Rates saved.'), findsOneWidget);
  });
}
