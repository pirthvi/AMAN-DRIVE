import 'package:aman_drive/ride_api.dart';
import 'package:aman_drive/ride_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _WaitingApi extends RideApi {
  _WaitingApi() : super('test');
  int? minutes;
  bool? approved;

  bool offerDestination = false;
  bool? destinationApproved;

  @override
  Future<Map<String, dynamic>> destinationChange(int id) async => {
    'original_fare_paisa': 200000,
    'fare_paisa': destinationApproved == true ? 250000 : 200000,
    'can_request': !offerDestination,
    'request': offerDestination
        ? {
            'proposed_dropoff': 'New destination',
            'fare_paisa': 250000,
            'status': switch (destinationApproved) {
              true => 'approved',
              false => 'declined',
              null => 'pending',
            },
          }
        : null,
  };

  @override
  Future<void> decideDestination(int id, {required bool approve}) async {
    destinationApproved = approve;
  }

  @override
  Future<Map<String, dynamic>> getRide(int id) async => {
    'pickup': 'Pickup address',
    'dropoff': destinationApproved == true
        ? 'New destination'
        : 'Destination address',
    'status': 'in_progress',
  };

  @override
  Future<Map<String, dynamic>> waitingCharge(int id) async => {
    'fare_paisa': destinationApproved == true ? 250000 : 200000,
    'total_paisa':
        (destinationApproved == true ? 250000 : 200000) +
        (approved == true ? 15000 : 0),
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
  testWidgets('Customer reviews and approves the revised destination fare', (
    tester,
  ) async {
    final api = _WaitingApi()..offerDestination = true;
    Future<void> open(bool driver) async {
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

    await open(true);
    final approve = find.text('Approve destination · PKR 2500.00');
    expect(approve, findsNothing);
    await open(false);
    expect(find.text('Destination address'), findsOneWidget);
    expect(find.text('New destination · New destination'), findsOneWidget);
    await tester.ensureVisible(approve);
    await tester.tap(approve);
    await tester.pumpAndSettle();
    expect(api.destinationApproved, isTrue);
    expect(find.text('New destination'), findsOneWidget);
    expect(find.text('PKR 2500.00'), findsNWidgets(2));
    expect(approve, findsNothing);
  });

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
