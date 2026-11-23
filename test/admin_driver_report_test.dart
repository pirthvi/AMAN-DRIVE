import 'package:aman_drive/admin_driver_report_screen.dart';
import 'package:aman_drive/ride_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ReportApi extends RideApi {
  _ReportApi() : super('test');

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
}
