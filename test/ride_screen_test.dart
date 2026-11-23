import 'package:aman_drive/fare_offers_screen.dart';
import 'package:aman_drive/ride_api.dart';
import 'package:aman_drive/ride_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _RideApi extends RideApi {
  _RideApi() : super('test-session');

  final rides = <Map<String, dynamic>>[];
  int deletionRequests = 0;

  final quoteCursors = <int?>[];

  @override
  Future<({List<Map<String, dynamic>> quotes, int? nextBeforeId})>
  driverQuotes({int? beforeId}) async {
    quoteCursors.add(beforeId);
    return (
      quotes: [
        {
          'id': beforeId == null ? 42 : 18,
          'ride_id': beforeId == null ? 8 : 2,
          'amount_paisa': 150000,
          'outcome': beforeId == null ? 'pending' : 'not_selected',
        },
      ],
      nextBeforeId: beforeId == null ? 42 : null,
    );
  }

  bool driverAssented = false;
  bool createsNegotiatedBooking = false;
  bool collectsQuotes = false;
  int availableQuotes = 5;
  int offerReads = 0;
  DateTime? offersServerTime;
  DateTime? offersExpiry;
  String? quoteOutcome;
  int? chosenQuote;

  @override
  Future<void> selectDriverQuote(int id, int quoteId) async {
    chosenQuote = quoteId;
  }

  bool skipped = false;

  @override
  Future<void> skipFare(int id, int offerId) async {
    expect(offerId, 17);
    skipped = true;
  }

  bool canCancelBooking = false;
  bool bookingCancelled = false;

  @override
  Future<void> cancelFareBooking(int id) async {
    bookingCancelled = true;
  }

  bool canRejectOffer = false;
  String? rejectedBy;

  @override
  Future<void> rejectFare(int id, int offerId) async {
    expect(offerId, 17);
    rejectedBy = 'customer';
  }

  final lockedOffers = <int>[];

  final commissionCursors = <int?>[];

  @override
  Future<
    ({
      List<Map<String, dynamic>> entries,
      int? nextBeforeId,
      Map<String, dynamic>? balance,
    })
  >
  driverCommission({int? beforeId}) async {
    commissionCursors.add(beforeId);
    return (
      entries: [
        {
          'ride_id': beforeId == null ? 42 : 18,
          'transportation_fare_paisa': 150000,
          'commission_paisa': 15000,
          'recorded_at': '2026-11-23T10:00:00Z',
          'due_at': '2026-11-30T10:00:00Z',
          'paid_at': beforeId == null ? null : '2026-11-25T10:00:00Z',
        },
      ],
      balance: {
        'unpaid_paisa': 15000,
        'next_due_at': '2026-11-30T10:00:00Z',
        'rides_locked': true,
      },
      nextBeforeId: beforeId == null ? 42 : null,
    );
  }

  @override
  Future<Map<String, dynamic>> fareOffers(int id) async {
    offerReads++;
    return {
      'expires_at':
          (offersExpiry ?? DateTime.now().add(const Duration(minutes: 10)))
              .toIso8601String(),
      'server_time': offersServerTime?.toIso8601String(),
      'quote_outcome': quoteOutcome,
      'own_quote_paisa': 150000,
      'collecting_quotes': collectsQuotes && chosenQuote == null,
      'quotes': [
        for (var i = 1; i <= availableQuotes; i++)
          {'id': i, 'amount_paisa': 100000 + i * 10000},
      ],
      'agreement': null,
      'can_skip': !skipped,
      'can_cancel': canCancelBooking && !bookingCancelled,
      'customer_cancelled': bookingCancelled,
      'can_reject': canRejectOffer && rejectedBy == null,
      'rejected_by': rejectedBy,
      'offers': [
        {
          'id': 17,
          'amount_paisa': 150000,
          'offered_by': 'driver',
          'driver_assented': driverAssented,
        },
      ],
    };
  }

  @override
  Future<void> lockFare(int id, int offerId) async {
    lockedOffers.add(offerId);
  }

  @override
  Future<void> requestAccountDeletion() async {
    deletionRequests++;
  }

  @override
  Future<List<Map<String, dynamic>>> list({required bool driver}) async => rides
      .where((ride) => !driver || (ride['status'] == 'requested' && !skipped))
      .toList();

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
  Future<({int id, bool negotiated})> bookRide({
    required String pickup,
    required String dropoff,
    required String mode,
    required String vehicle,
    double? pickupLatitude,
    double? pickupLongitude,
    int? offerPaisa,
    ({double latitude, double longitude})? destination,
  }) async {
    await request(pickup, dropoff);
    rides.last.addAll({
      'booking_mode': mode,
      'vehicle_type': vehicle,
      'negotiated': createsNegotiatedBooking,
    });
    return (id: rides.last['id'] as int, negotiated: createsNegotiatedBooking);
  }

  @override
  Future<void> accept(int id) async {
    rides.singleWhere((ride) => ride['id'] == id)['status'] = 'accepted';
  }
}

void main() {
  testWidgets('Offer time uses server time and disappears at expiry', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final server = DateTime.utc(2020, 1, 1);
    final api = _RideApi()
      ..offersServerTime = server
      ..offersExpiry = server.add(const Duration(seconds: 100));
    await tester.pumpWidget(
      MaterialApp(home: FareOffersScreen(api: api, rideId: 1, driver: false)),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining(RegExp(r'Time left · 1:(39|40)')),
      findsOneWidget,
    );
    api.offersServerTime = server.add(const Duration(seconds: 100));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('Time left'), findsNothing);
    expect(find.text('This fare negotiation has expired.'), findsOneWidget);
    expect(find.text('Send counteroffer'), findsNothing);
  });

  testWidgets('Customer can cancel a booking only after confirmation', (
    tester,
  ) async {
    final api = _RideApi()..canCancelBooking = true;
    await tester.pumpWidget(
      MaterialApp(home: FareOffersScreen(api: api, rideId: 1, driver: false)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel booking'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep booking'));
    await tester.pumpAndSettle();
    expect(api.bookingCancelled, isFalse);

    await tester.tap(find.text('Cancel booking'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Cancel booking'));
    await tester.pumpAndSettle();
    expect(api.bookingCancelled, isTrue);
    expect(find.text('The customer cancelled this booking.'), findsOneWidget);
    expect(find.text('Cancel booking'), findsNothing);
  });

  testWidgets('Customer ride list shows quote count and confirmation status', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final api = _RideApi();
    final ride = <String, dynamic>{
      'id': 1,
      'pickup': 'A',
      'dropoff': 'B',
      'status': 'requested',
      'negotiated': true,
      'fare_state': 'collecting',
      'driver_quote_count': 3,
    };
    api.rides.add(ride);
    await tester.pumpWidget(
      MaterialApp(home: RideScreen(api: api, driver: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Driver offers (3/5)'), findsOneWidget);
    expect(find.text('Fare offers'), findsOneWidget);

    ride['fare_state'] = 'negotiating';
    await tester.tap(find.byTooltip('Refresh rides'));
    await tester.pumpAndSettle();
    expect(find.text('Fare confirmation pending'), findsOneWidget);
    expect(find.text('Driver offers (3/5)'), findsNothing);
  });

  testWidgets('Driver can reopen offers from their private history', (
    tester,
  ) async {
    final api = _RideApi();
    await tester.pumpWidget(
      MaterialApp(home: RideScreen(api: api, driver: true)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('My fare offers'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for customer selection'), findsOneWidget);
    final latest = find.text('Ride #8 · PKR 1500.00');
    expect(latest, findsOneWidget);
    await tester.tap(find.text('Load older offers'));
    await tester.pumpAndSettle();
    expect(find.text('Customer chose another driver'), findsOneWidget);
    expect(api.quoteCursors, [null, 42]);
    await tester.tap(latest);
    await tester.pumpAndSettle();
    expect(find.text('Fare offers'), findsOneWidget);
    expect(api.offerReads, 1);
  });

  testWidgets('Driver sees choice outcome and their own quote', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final api = _RideApi();
    await tester.pumpWidget(
      MaterialApp(home: FareOffersScreen(api: api, rideId: 1, driver: true)),
    );
    await tester.pumpAndSettle();
    api.quoteOutcome = 'not_selected';
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('The customer chose another driver.'), findsOneWidget);
    expect(find.text('Your offer · PKR 1500.00'), findsOneWidget);
    expect(find.text('Agree to fare'), findsNothing);
    expect(find.text('Back to available rides'), findsOneWidget);
    final selectedApi = _RideApi()..quoteOutcome = 'selected';
    await tester.pumpWidget(
      MaterialApp(
        home: FareOffersScreen(
          key: const ValueKey('selected'),
          api: selectedApi,
          rideId: 1,
          driver: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('The customer chose you.'), findsOneWidget);
  });

  testWidgets('Open offers refresh automatically and stop after leaving', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final api = _RideApi()
      ..collectsQuotes = true
      ..availableQuotes = 0;
    await tester.pumpWidget(
      MaterialApp(home: FareOffersScreen(api: api, rideId: 1, driver: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Driver offers (0/5)'), findsOneWidget);
    final before = api.offerReads;

    api.availableQuotes = 2;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(api.offerReads, before + 1);
    expect(find.text('Driver offers (2/5)'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
    expect(api.offerReads, before + 1);
  });

  testWidgets('Customer chooses a driver from five separate offers', (
    tester,
  ) async {
    final api = _RideApi()..collectsQuotes = true;
    await tester.pumpWidget(
      MaterialApp(home: FareOffersScreen(api: api, rideId: 1, driver: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Driver offers (5/5)'), findsOneWidget);
    expect(find.text('Choose'), findsNWidgets(5));
    await tester.tap(find.text('Choose').at(1));
    await tester.pumpAndSettle();
    expect(find.text('Choose driver offering PKR 1200.00?'), findsOneWidget);
    await tester.tap(find.text('Choose driver'));
    await tester.pumpAndSettle();
    expect(api.chosenQuote, 2);
    expect(find.text('Send counteroffer'), findsOneWidget);
  });

  testWidgets('Driver skips an opening offer and returns to available rides', (
    tester,
  ) async {
    final api = _RideApi();
    api.rides.add({
      'id': 1,
      'pickup': 'A',
      'dropoff': 'B',
      'status': 'requested',
      'negotiated': true,
    });
    await tester.pumpWidget(
      MaterialApp(home: RideScreen(api: api, driver: true)),
    );
    await tester.pumpAndSettle();
    final offers = find.text('Fare offers');
    await tester.ensureVisible(offers);
    await tester.tap(offers);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Skip offer'));
    await tester.pumpAndSettle();
    expect(api.skipped, isTrue);
    expect(find.text('No available rides.'), findsOneWidget);
  });

  testWidgets('Rejecting a fare requires confirmation and closes the offer', (
    tester,
  ) async {
    final api = _RideApi()..canRejectOffer = true;
    await tester.pumpWidget(
      MaterialApp(home: FareOffersScreen(api: api, rideId: 1, driver: false)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reject offer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep negotiating'));
    await tester.pumpAndSettle();
    expect(api.rejectedBy, isNull);

    await tester.tap(find.text('Reject offer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End negotiation'));
    await tester.pumpAndSettle();
    expect(api.rejectedBy, 'customer');
    expect(find.text('The customer rejected the fare offer.'), findsOneWidget);
    expect(find.text('Reject offer'), findsNothing);
  });

  testWidgets('Driver can view and page through recorded commissions', (
    tester,
  ) async {
    final api = _RideApi();
    await tester.pumpWidget(
      MaterialApp(home: RideScreen(api: api, driver: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Commission history'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: RideScreen(key: const ValueKey('driver'), api: api, driver: true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commission history'));
    await tester.pumpAndSettle();
    expect(find.text('Ride #42'), findsOneWidget);
    expect(find.textContaining('Agreed fare: PKR 1500.00'), findsOneWidget);
    expect(
      find.textContaining('Commission recorded: PKR 150.00'),
      findsOneWidget,
    );

    expect(find.text('Unpaid commission: PKR 150.00'), findsOneWidget);
    expect(find.textContaining('New rides are locked'), findsOneWidget);
    expect(find.textContaining('Payment due:'), findsOneWidget);
    await tester.tap(find.text('Load older entries'));
    await tester.pumpAndSettle();
    expect(find.text('Ride #42'), findsOneWidget);
    expect(find.text('Ride #18'), findsOneWidget);
    expect(find.text('Load older entries'), findsNothing);
    expect(api.commissionCursors, [null, 42]);
  });

  testWidgets('Only the customer sees lock after driver assent', (
    tester,
  ) async {
    final api = _RideApi();
    Future<void> showOffers(bool driver) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          home: FareOffersScreen(api: api, rideId: 1, driver: driver),
        ),
      );
      await tester.pumpAndSettle();
    }

    final lock = find.text('Lock fare · PKR 1500.00');
    await showOffers(false);
    expect(lock, findsNothing);
    await showOffers(true);
    expect(find.text('Agree to fare'), findsOneWidget);
    expect(lock, findsNothing);

    api.driverAssented = true;
    await showOffers(true);
    expect(lock, findsNothing);
    expect(find.text('Agree to fare'), findsNothing);
    await showOffers(false);
    expect(lock, findsOneWidget);
    await tester.tap(lock);
    await tester.pumpAndSettle();
    expect(api.lockedOffers, [17]);
  });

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

  for (final negotiated in [false, true]) {
    testWidgets(
      negotiated
          ? 'Negotiated booking opens Fare offers'
          : 'Customer can request a ride and see it in My rides',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(800, 1000);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final api = _RideApi()..createsNegotiatedBooking = negotiated;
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

        if (negotiated) {
          expect(find.text('Fare offers'), findsOneWidget);
          expect(api.offerReads, 1);
          await tester.pageBack();
          await tester.pumpAndSettle();
        } else {
          expect(api.offerReads, 0);
        }
        expect(find.text('Station → Airport'), findsOneWidget);
        expect(find.text('City to City · AC Car · requested'), findsOneWidget);
      },
    );
  }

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
