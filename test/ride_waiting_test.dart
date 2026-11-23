import 'package:aman_drive/ride_api.dart';
import 'package:aman_drive/ride_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _WaitingApi extends RideApi {
  _WaitingApi() : super('test');
  int? minutes;
  bool? approved;

  @override
  Future<Map<String, dynamic>> getRide(int id) async => {
    'pickup': 'Pickup address',
    'dropoff': 'Destination address',
    'status': 'in_progress',
  };

  @override
  Future<Map<String, dynamic>> waitingCharge(int id) async => {
    'fare_paisa': 200000,
    'total_paisa': approved == true ? 215000 : 200000,
    'can_request': minutes == null,
    'request': minutes == null
        ? null
        : {
            'minutes': minutes,
            'amount_paisa': 15000,
            'status': switch (approved) {
              true => 'approved',
              false => 'declined',
              null => 'pending',
            },
          },
  };

  @override
  Future<void> requestWaitingCharge(int id, int minutes) async {
    this.minutes = minutes;
  }

  @override
  Future<void> decideWaitingCharge(int id, {required bool approve}) async {
    approved = approve;
  }
}

void main() {
  for (final decision in [true, false]) {
    testWidgets(
      'Customer can ${decision ? 'approve' : 'decline'} driver waiting charge',
      (tester) async {
        final api = _WaitingApi();
        Future<void> showRide(bool driver) async {
          await tester.pumpWidget(
            MaterialApp(
              home: RideDetailScreen(
                key: ValueKey(driver),
                api: api,
                rideId: 9,
                driver: driver,
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        await showRide(true);
        final request = find.text('Request waiting charge');
        await tester.ensureVisible(request);
        await tester.tap(request);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField), '12');
        await tester.tap(find.text('Send request'));
        await tester.pumpAndSettle();
        expect(api.minutes, 12);
        expect(find.text('Approve PKR 150.00'), findsNothing);

        await showRide(false);
        final action = find.text(
          decision ? 'Approve PKR 150.00' : 'Decline waiting charge',
        );
        await tester.ensureVisible(action);
        expect(find.text('PKR 2000.00'), findsNWidgets(2));
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(api.approved, decision);
        expect(
          find.text('PKR 2150.00'),
          decision ? findsOneWidget : findsNothing,
        );
        expect(
          find.textContaining(
            decision ? 'Approved by customer' : 'Declined by customer',
          ),
          findsOneWidget,
        );
      },
    );
  }
}
