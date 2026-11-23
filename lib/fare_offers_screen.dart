import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'ride_api.dart';

int? parseFarePaisa(String input) {
  final amount = input.trim();
  if (!RegExp(r'^\d{1,8}(\.\d{1,2})?$').hasMatch(amount)) return null;
  final parts = amount.split('.');
  final paisa =
      int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
  return paisa > 0 && paisa <= 2147483647 ? paisa : null;
}

String _rupees(int paisa) => 'PKR ${(paisa / 100).toStringAsFixed(2)}';

class FareOffersScreen extends StatefulWidget {
  const FareOffersScreen({
    super.key,
    required this.api,
    required this.rideId,
    required this.driver,
  });

  final RideApi api;
  final int rideId;
  final bool driver;

  @override
  State<FareOffersScreen> createState() => _FareOffersScreenState();
}

class _FareOffersScreenState extends State<FareOffersScreen> {
  Map<String, dynamic>? _offers;
  Object? _loadError;
  DateTime? _deadline;
  bool _loading = false;
  bool _busy = false;
  late final Timer _poll;
  final _offer = TextEditingController();

  Duration? get _timeLeft => _deadline?.difference(DateTime.now());

  bool get _actionsDisabled =>
      _busy ||
      _loading ||
      _loadError != null ||
      (_timeLeft?.inMicroseconds ?? 1) <= 0;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final offers = _offers;
      if (offers?['agreement'] != null ||
          offers?['rejected_by'] != null ||
          offers?['quote_outcome'] == 'not_selected' ||
          offers?['quote_outcome'] == 'closed' ||
          offers?['quote_outcome'] == 'cancelled' ||
          offers?['customer_cancelled'] == true) {
        return;
      }
      if (_deadline != null) setState(() {});
      if ((_timeLeft?.inMicroseconds ?? 1) <= 0) {
        timer.cancel();
      } else if (timer.tick % 5 == 0) {
        _refresh();
      }
    });
    _refresh();
  }

  @override
  void dispose() {
    _poll.cancel();
    _offer.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_busy || _loading) return;
    setState(() => _loading = true);
    try {
      final offers = await widget.api.fareOffers(widget.rideId);
      if (!mounted) return;
      final expiresAt = DateTime.parse(offers['expires_at'] as String);
      final serverTime = DateTime.tryParse(
        offers['server_time'] as String? ?? '',
      );
      setState(() {
        _deadline = serverTime == null
            ? expiresAt
            : DateTime.now().add(expiresAt.difference(serverTime));
        _offers = offers;
        _loadError = null;
      });
    } catch (error) {
      if (mounted) setState(() => _loadError = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submit(Future<void> Function() action) async {
    if (_actionsDisabled) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) _offer.clear();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _refresh();
      }
    }
  }

  Future<void> _skip(int offerId) async {
    if (_actionsDisabled) return;
    setState(() => _busy = true);
    try {
      await widget.api.skipFare(widget.rideId, offerId);
      if (mounted) Navigator.of(context).pop(false);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$error')));
      _refresh();
    }
  }

  Future<void> _cancelBooking() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel this booking?'),
        content: const Text('The ride request and its fare offers will close.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep booking'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel booking'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _submit(() => widget.api.cancelFareBooking(widget.rideId));
  }

  Future<void> _reject(int offerId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reject this fare offer?'),
        content: const Text(
          'This ends the fare negotiation. The ride will stay unconfirmed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep negotiating'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('End negotiation'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _submit(() => widget.api.rejectFare(widget.rideId, offerId));
  }

  Future<void> _assent(
    int offerId,
    int? commissionBps, {
    int? quotePaisa,
  }) async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('Turn on GPS to agree to this fare.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission != LocationPermission.always &&
        permission != LocationPermission.whileInUse) {
      throw Exception('Allow location access to agree to this fare.');
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 15),
      ),
    );
    if (!mounted) return;
    await widget.api.assentToFare(
      widget.rideId,
      offerId,
      position.latitude,
      position.longitude,
      expectedCommissionBps: commissionBps,
      quotePaisa: quotePaisa,
    );
  }

  Future<void> _chooseDriver(int quoteId, String fare) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Choose driver offering $fare?'),
        content: const Text(
          'You can lock this fare or send a counteroffer to this driver.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Choose driver'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _submit(() => widget.api.selectDriverQuote(widget.rideId, quoteId));
  }

  List<Widget> _quoteActions(Map<String, dynamic> data, int openingId) {
    final quotes = (data['quotes'] as List).cast<Map<String, dynamic>>();
    if (!widget.driver) {
      return [
        Text('Driver offers (${quotes.length}/5)'),
        if (quotes.isEmpty) const Text('Waiting for drivers to send offers.'),
        for (final (index, quote) in quotes.indexed)
          ListTile(
            title: Text(
              'Driver ${index + 1} · ${_rupees(quote['amount_paisa'] as int)}',
            ),
            trailing: TextButton(
              onPressed: _actionsDisabled
                  ? null
                  : () => _chooseDriver(
                      quote['id'] as int,
                      _rupees(quote['amount_paisa'] as int),
                    ),
              child: const Text('Choose'),
            ),
          ),
      ];
    }
    if (quotes.isNotEmpty) {
      return [
        Text('Quote sent · ${_rupees(quotes.single['amount_paisa'] as int)}'),
        const Text('Waiting for the customer to choose a driver.'),
      ];
    }

    final commission = data['commission_bps'] as int?;
    return [
      FilledButton(
        onPressed: _actionsDisabled
            ? null
            : () => _submit(() => _assent(openingId, commission)),
        child: const Text('Offer customer’s fare'),
      ),
      TextField(
        controller: _offer,
        enabled: !_busy,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: 'Your fare (PKR)'),
      ),
      if (commission != null)
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _offer,
          builder: (context, value, _) {
            final amount = value.text.trim().isEmpty
                ? (data['offers'] as List).first['amount_paisa'] as int
                : parseFarePaisa(value.text);
            if (amount == null) return const SizedBox.shrink();
            final deduction = (amount * commission + 5000) ~/ 10000;
            return Text('After commission · ${_rupees(amount - deduction)}');
          },
        ),
      OutlinedButton(
        onPressed: _actionsDisabled
            ? null
            : () => _submit(() async {
                final amount = parseFarePaisa(_offer.text);
                if (amount == null) {
                  throw Exception('Enter a valid amount in rupees.');
                }
                await _assent(openingId, commission, quotePaisa: amount);
              }),
        child: const Text('Send your fare'),
      ),
      if (data['can_skip'] == true)
        OutlinedButton(
          onPressed: _actionsDisabled ? null : () => _skip(openingId),
          child: const Text('Skip offer'),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Fare offers'),
      actions: [
        IconButton(
          tooltip: 'Refresh offers',
          onPressed: _busy || _loading ? null : _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(child: _buildOffers(context)),
  );

  Widget _buildOffers(BuildContext context) {
    final result = _offers;
    if (result == null) {
      return Center(
        child: _loadError == null
            ? const CircularProgressIndicator()
            : Text('Could not load offers. $_loadError'),
      );
    }
    final outcome = result['quote_outcome'];
    if (outcome == 'not_selected' ||
        outcome == 'closed' ||
        outcome == 'cancelled') {
      final amount = _rupees(result['own_quote_paisa'] as int);
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            outcome == 'not_selected'
                ? 'The customer chose another driver.'
                : outcome == 'cancelled'
                ? 'The customer cancelled this booking.'
                : 'Fare offers have closed for this ride.',
          ),
          Text('Your offer · $amount'),
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Back to available rides'),
          ),
        ],
      );
    }
    final offers = (result['offers'] as List).cast<Map<String, dynamic>>();
    if (offers.isEmpty) {
      return const Center(child: Text('No fare offers.'));
    }
    final latest = offers.last;
    final id = latest['id'] as int;
    final agreed = latest['driver_assented'] == true;
    final locked = result['agreement'] as Map<String, dynamic>?;
    final timeLeft = _timeLeft!;
    final expired = timeLeft.inMicroseconds <= 0;
    final secondsLeft = (timeLeft.inMilliseconds + 999) ~/ 1000;
    final minutes = secondsLeft ~/ 60;
    final seconds = (secondsLeft % 60).toString().padLeft(2, '0');
    final role = widget.driver ? 'driver' : 'customer';

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (_loadError != null)
          const Text('Could not refresh offers. Try Refresh offers.'),
        if (outcome == 'selected') ...[
          const Text('The customer chose you.'),
          Text(
            'Your initial offer · ${_rupees(result['own_quote_paisa'] as int)}',
          ),
        ],
        if (!expired &&
            locked == null &&
            result['rejected_by'] == null &&
            result['customer_cancelled'] != true)
          Text('Time left · $minutes:$seconds'),
        for (final entry in offers)
          ListTile(
            title: Text(_rupees(entry['amount_paisa'] as int)),
            subtitle: Text(
              entry['offered_by'] == 'driver'
                  ? 'Driver offer'
                  : 'Customer offer',
            ),
          ),
        if (locked != null) ...[
          Text('Locked fare: ${_rupees(locked['amount_paisa'] as int)}'),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open ride'),
          ),
        ] else if (result['customer_cancelled'] == true)
          const Text('The customer cancelled this booking.')
        else if (result['rejected_by'] case final String rejectedBy)
          Text(
            rejectedBy == 'driver'
                ? 'The driver rejected the fare offer.'
                : 'The customer rejected the fare offer.',
          )
        else if (expired)
          const Text('This fare negotiation has expired.')
        else if (result['collecting_quotes'] == true)
          ..._quoteActions(result, id)
        else ...[
          if (latest['driver_after_commission_paisa'] case final int takeHome)
            Text('Driver receives ${_rupees(takeHome)} after commission.'),
          if (agreed)
            const Text(
              'Driver agreed. Waiting for the customer to lock the fare.',
            ),
          if (widget.driver && !agreed)
            FilledButton(
              onPressed: _actionsDisabled
                  ? null
                  : () => _submit(
                      () => _assent(id, result['commission_bps'] as int?),
                    ),
              child: const Text('Agree to fare'),
            ),
          if (!widget.driver && agreed)
            FilledButton(
              onPressed: _actionsDisabled
                  ? null
                  : () => _submit(() async {
                      await widget.api.lockFare(widget.rideId, id);
                      if (context.mounted) Navigator.pop(context, true);
                    }),
              child: Text(
                'Lock fare · ${_rupees(latest['amount_paisa'] as int)}',
              ),
            ),
          if (widget.driver && result['can_skip'] == true)
            OutlinedButton(
              onPressed: _actionsDisabled ? null : () => _skip(id),
              child: const Text('Skip offer'),
            ),
          if (result['can_reject'] == true)
            OutlinedButton(
              onPressed: _actionsDisabled ? null : () => _reject(id),
              child: const Text('Reject offer'),
            ),
          if (latest['offered_by'] != role) ...[
            TextField(
              controller: _offer,
              enabled: !_busy,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Counteroffer (PKR)',
              ),
            ),
            OutlinedButton(
              onPressed: _actionsDisabled
                  ? null
                  : () => _submit(() async {
                      final amount = parseFarePaisa(_offer.text);
                      if (amount == null) {
                        throw Exception('Enter a valid amount in rupees.');
                      }
                      await widget.api.counterFare(widget.rideId, id, amount);
                    }),
              child: const Text('Send counteroffer'),
            ),
          ],
        ],
        if (!widget.driver && result['can_cancel'] == true && !expired)
          OutlinedButton(
            onPressed: _actionsDisabled ? null : _cancelBooking,
            child: const Text('Cancel booking'),
          ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
