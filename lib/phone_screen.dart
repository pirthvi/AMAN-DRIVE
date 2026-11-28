import 'otp_screen.dart';
import 'auth_api.dart';

import 'package:flutter/material.dart';

class PhoneScreen extends StatefulWidget {
  final String role;
  const PhoneScreen({super.key, required this.role});

  @override
  State<PhoneScreen> createState() => _PhoneScreenState();
}

class _PhoneScreenState extends State<PhoneScreen> {
  final formKey = GlobalKey<FormState>();
  final phoneController = TextEditingController();

  @override
  void dispose() {
    phoneController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('${widget.role} sign in')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(
                      Icons.phone_android,
                      size: 64,
                      color: Color(0xFF087F5B),
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'Enter your mobile number',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('Use your Pakistani mobile number.'),
                    const SizedBox(height: 24),
                    TextFormField(
                      controller: phoneController,
                      keyboardType: TextInputType.phone,
                      autofillHints: const [
                        AutofillHints.telephoneNumberNational,
                      ],
                      decoration: const InputDecoration(
                        labelText: 'Mobile number',
                        hintText: '03XXXXXXXXX',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        final number = (value ?? '').replaceAll(
                          RegExp(r'[\s()-]'),
                          '',
                        );
                        if (!RegExp(r'^(03\d{9}|\+923\d{9}|923\d{9})$')
                            .hasMatch(number)) {
                          return 'Enter a valid number, e.g. 03XXXXXXXXX';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: () async {
                        if (!formKey.currentState!.validate()) return;
                        try {
                          final requestedPhone = phoneController.text.trim();
                          final result = await AuthApi.requestOtp(
                            requestedPhone,
                          );
                          if (!context.mounted) return;
                          final resendAfter = result['resend_after'];
                          final message = result['sms_sent'] == true
                              ? 'OTP SMS sent.'
                              : 'Development code generated. No SMS sent.';
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text(message)));
                          await Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => OtpScreen(
                                phone: requestedPhone,
                                role: widget.role.toLowerCase(),
                                resendAfterSeconds: resendAfter is int
                                    ? resendAfter
                                    : 60,
                              ),
                            ),
                          );
                        } catch (error) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('OTP request failed: $error'),
                            ),
                          );
                        }
                      },
                      child: const Text('Check number'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
