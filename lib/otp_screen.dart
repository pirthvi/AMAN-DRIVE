import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'auth_api.dart';
import 'driver_application_screen.dart';
import 'ride_api.dart';
import 'ride_screen.dart';

class OtpScreen extends StatefulWidget {
  final String phone;
  final String role;
  final int resendAfterSeconds;

  const OtpScreen({
    super.key,
    required this.phone,
    required this.role,
    this.resendAfterSeconds = 60,
  });

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final _code = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  bool _resending = false;
  Timer? _resendTimer;
  int _resendSeconds = 0;

  bool get _working => _busy || _resending;
  String? _error;
  RideApi? _session;
  bool _canReviewDrivers = false;
  bool _canManagePricing = false;

  @override
  void initState() {
    super.initState();
    _startResendTimer(widget.resendAfterSeconds);
  }

  void _startResendTimer(int seconds) {
    _resendTimer?.cancel();
    _resendSeconds = seconds;
    if (seconds <= 0) return;
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final remaining = (seconds - timer.tick).clamp(0, seconds);
      setState(() => _resendSeconds = remaining);
      if (remaining == 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _resend() async {
    if (_working || _resendSeconds > 0 || _session != null) return;
    setState(() {
      _resending = true;
      _error = null;
    });
    try {
      final response = await AuthApi.requestOtp(widget.phone);
      if (!mounted) return;
      final retryAfter = response['resend_after'];
      _code.clear();
      setState(() => _startResendTimer(retryAfter is int ? retryAfter : 60));
      final message = response['sms_sent'] == true
          ? 'New verification SMS sent.'
          : 'New development code generated. No SMS sent.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = 'Could not resend code. $error');
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  Future<void> _verify() async {
    if (_working || (_session == null && !_form.currentState!.validate())) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = _session ?? await _verifySession();
      if (!mounted) return;
      _session = api;
      final driver = widget.role == 'driver';
      final approved = driver && await api.isApprovedDriver();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => driver && !approved
              ? DriverApplicationScreen(accessToken: api.token)
              : RideScreen(
                  api: api,
                  driver: driver,
                  canReviewDrivers: _canReviewDrivers,
                  canManagePricing: _canManagePricing,
                ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<RideApi> _verifySession() async {
    final result = await AuthApi.verifyOtp(
      widget.phone,
      _code.text,
      widget.role,
    );
    final token = result['access_token'];
    if (token is! String || token.trim().isEmpty) {
      throw Exception('Login token missing. Please sign in again.');
    }
    _canReviewDrivers = result['can_review_drivers'] == true;
    _canManagePricing = result['can_manage_pricing'] == true;
    return RideApi(token);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Verify your number')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 24),
            Icon(
              _session == null
                  ? Icons.lock_outline
                  : Icons.check_circle_outline,
              size: 72,
              color: const Color(0xFF087F63),
            ),
            const SizedBox(height: 24),
            if (_session == null) ...[
              Text(
                'Enter the 6-digit code for ${widget.phone}',
                style: const TextStyle(fontSize: 22),
              ),
              const SizedBox(height: 24),
              Form(
                key: _form,
                child: TextFormField(
                  controller: _code,
                  enabled: !_working,
                  keyboardType: TextInputType.number,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: 'Verification code',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) =>
                      RegExp(r'^[0-9]{6}$').hasMatch(value ?? '')
                      ? null
                      : 'Enter all 6 digits.',
                ),
              ),
            ],
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _working ? null : _verify,
              child: Text(
                _busy
                    ? 'Verifying...'
                    : (_session == null ? 'Verify code' : 'Retry'),
              ),
            ),
            if (_session == null)
              TextButton(
                onPressed: _working || _resendSeconds > 0 ? null : _resend,
                child: Text(
                  _resending
                      ? 'Sending...'
                      : _resendSeconds > 0
                      ? 'Resend code in ${_resendSeconds}s'
                      : 'Resend code',
                ),
              ),
          ],
        ),
      ),
    );
  }
}
