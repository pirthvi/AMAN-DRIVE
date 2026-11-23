import 'package:aman_drive/ride_api.dart';
import 'package:aman_drive/ride_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _RideApi extends RideApi {
  _RideApi() : super('test-session');

  final rides = <Map<String, dynamic>>[];
  int deletionRequests = 0;

  @override
  Future<void> requestAccountDeletion() async {
    deletionRequests++;
  }

  @override
  Future<List<Map<String, dynamic>>> list({required bool driver}) async =>
      rides.where((ride) => !driver || ride['status'] == 'requested').toList();

  @override
  Future<List<Map<String, dynamic>>> listAssigned() async =>
      rides.where((ride) => ride['status'] == 'accepted').toList();

  @override
  Future<void> request(String pickup, String dropoff) async {
    rides.add({
      'id': 1,
      'pickup': pickup,
      'dropoff': dropoff,
      'status': 'requested',
    });
  }

  @override
  Future<void> bookRide({
    required String pickup,
    required String dropoff,
    required String mode,
    required String vehicle,
    double? pickupLatitude,
    double? pickupLongitude,
  }) async {
    await request(pickup, dropoff);
    rides.last.addAll({'booking_mode': mode, 'vehicle_type': vehicle});
  }

  @override
  Future<void> accept(int id) async {
    rides.singleWhere((ride) => ride['id'] == id)['status'] = 'accepted';
  }
}

void main() {
  for (final driver in [false, true]) {
    testWidgets(
      '${driver ? 'Driver' : 'Customer'} must confirm an account deletion request',
      (tester) async {
        final api = _RideApi();
        await tester.pumpWidget(
          MaterialApp(
            home: RideScreen(api: api, driver: driver),
          ),
        );
        await tester.pumpAndSettle();

        for (final action in ['Cancel', 'Submit request']) {
          await tester.tap(find.byTooltip('Account options'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Request account deletion'));
          await tester.pumpAndSettle();
          await tester.tap(find.text(action));
          await tester.pumpAndSettle();
          expect(api.deletionRequests, action == 'Cancel' ? 0 : 1);
        }
        expect(
          find.text('Deletion request is pending review.'),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets('Customer can request a ride and see it in My rides', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final api = _RideApi();
    await tester.pumpWidget(
      MaterialApp(home: RideScreen(api: api, driver: false)),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Request ride'));
    await tester.tap(find.text('Request ride'));
    await tester.pumpAndSettle();
    expect(find.text('Enter Pickup.'), findsOneWidget);
    expect(api.rides, isEmpty);

    await tester.ensureVisible(find.text('City to City'));
    await tester.tap(find.text('City to City'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('AC Car'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'AC Car'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(TextFormField).at(0));
    await tester.enterText(find.byType(TextFormField).at(0), ' Station ');
    await tester.ensureVisible(find.byType(TextFormField).at(1));
    await tester.enterText(find.byType(TextFormField).at(1), ' Airport ');
    await tester.ensureVisible(find.text('Request ride'));
    await tester.tap(find.text('Request ride'));
    await tester.pumpAndSettle();
    expect(api.rides.single['booking_mode'], 'city_to_city');
    expect(api.rides.single['vehicle_type'], 'ac_car');

    expect(find.text('Station → Airport'), findsOneWidget);
    expect(find.text('City to City · AC Car · requested'), findsOneWidget);
  });

  testWidgets(
    'An accepted ride moves to My assigned rides and survives reopening',
    (tester) async {
      final api = _RideApi();
      await api.request('Station', 'Airport');
      await tester.pumpWidget(
        MaterialApp(home: RideScreen(api: api, driver: true)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();

      expect(api.rides.single['status'], 'accepted');
      expect(find.text('No available rides.'), findsOneWidget);
      expect(find.text('My assigned rides'), findsOneWidget);
      expect(find.text('Station → Airport'), findsOneWidget);
      expect(find.text('Accept'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(home: RideScreen(api: api, driver: true)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Station → Airport'), findsOneWidget);
      expect(find.text('accepted'), findsOneWidget);
    },
  );
}
