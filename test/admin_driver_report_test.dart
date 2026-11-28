import 'package:aman_drive/admin_driver_report_screen.dart';
import 'package:aman_drive/ride_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ReportApi extends RideApi {
  _ReportApi() : super('test');

  final payments = <(int, int)>[];

  @override
  Future<Map<String, dynamic>> overdueDriverCommission() async => {
    'drivers': [
      if (payments.isEmpty)
        {'driver_user_id': 2, 'overdue_entries': 1, 'overdue_paisa': 12500},
    ],
  };

  @override
  Future<List<Map<String, dynamic>>> unpaidDriverCommission(
    int driverId,
  ) async {
    expect(driverId, 2);
    return [
      {'id': 13, 'ride_id': 42, 'commission_paisa': 12500},
    ];
  }

  @override
  Future<void> recordDriverCommissionPayment(int driverId, int entryId) async {
    payments.add((driverId, entryId));
  }

  @override
  Future<Map<String, dynamic>> dailyDriverReport({DateTime? day}) async => {
    'day': '2026-11-23',
    'drivers': [
      for (final id in [1, 2])
        {
          'driver_user_id': id,
          'accepted_rides': 5,
          'completed_rides': 4,
          'recorded_rides': 4,
          'fare_paisa': 1000000,
          'commission_paisa': 100000,
        },
    ],
  };
}

void main() {
  testWidgets('Report displays daily totals and filters by driver', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: AdminDriverReportScreen(api: _ReportApi())),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Pakistan time'), findsOneWidget);
    expect(find.textContaining('5 accepted · 4 completed'), findsNWidgets(2));
    expect(
      find.textContaining('Commission recorded · PKR 1000.00'),
      findsNWidgets(2),
    );

    await tester.tap(find.byType(DropdownButton<int?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Driver #2').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('5 accepted · 4 completed'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Driver #1'), findsNothing);
    expect(find.widgetWithText(ListTile, 'Driver #2'), findsOneWidget);
  });

  testWidgets('Overdue report refreshes only after payment confirmation', (
    tester,
  ) async {
    final api = _ReportApi();
    await tester.pumpWidget(
      MaterialApp(home: AdminDriverReportScreen(api: api)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Overdue commission'));
    await tester.pumpAndSettle();
    expect(find.textContaining('PKR 125.00 overdue'), findsOneWidget);

    await tester.tap(find.byTooltip('View unpaid commission'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ride #42 · PKR 125.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.payments, isEmpty);
    expect(find.textContaining('PKR 125.00 overdue'), findsOneWidget);

    await tester.tap(find.byTooltip('View unpaid commission'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ride #42 · PKR 125.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record payment'));
    await tester.pumpAndSettle();
    expect(api.payments, [(2, 13)]);
    expect(find.text('No overdue driver commission.'), findsOneWidget);
  });
}
