import 'driver_application_screen.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'auth_api.dart';

class OtpScreen extends StatefulWidget {
  final String phone;
  final String role;

  const OtpScreen({super.key, required this.phone, required this.role});

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final _code = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _verifiedSession;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await AuthApi.verifyOtp(
        widget.phone,
        _code.text,
        widget.role,
      );
      if (!mounted) return;
      if (widget.role == 'driver') {
        final token = result['access_token'];
        if (token is! String || token.trim().isEmpty) {
          throw Exception('Login token missing. Please sign in again.');
        }
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => DriverApplicationScreen(accessToken: token),
          ),
        );
      } else {
        setState(() => _verifiedSession = result);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
              _verifiedSession == null
                  ? Icons.lock_outline
                  : Icons.check_circle_outline,
              size: 72,
              color: const Color(0xFF087F63),
            ),
            const SizedBox(height: 24),
            if (_verifiedSession != null)
              const Text(
                'Your phone number has been verified.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 24),
              )
            else ...[
              Text(
                'Enter the 6-digit code for ${widget.phone}',
                style: const TextStyle(fontSize: 22),
              ),
              const SizedBox(height: 24),
              Form(
                key: _form,
                child: TextFormField(
                  controller: _code,
                  enabled: !_busy,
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
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _verify,
                child: Text(_busy ? 'Verifying...' : 'Verify code'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
