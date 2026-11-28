import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'admin_applications_screen.dart';
import 'admin_driver_report_screen.dart';
import 'admin_pricing_screen.dart';
import 'auth_api.dart';
import 'ride_api.dart';

Uri _adminEndpoint(String action) {
  final base = AuthApi.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.parse('$base/admin/auth/$action');
  if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
    throw Exception('Admin sign-in requires an HTTPS server address.');
  }
  return uri;
}

class AdminSignInScreen extends StatefulWidget {
  const AdminSignInScreen({super.key});

  @override
  State<AdminSignInScreen> createState() => _AdminSignInScreenState();
}

class _AdminSignInScreenState extends State<AdminSignInScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await http
          .post(
            _adminEndpoint('login'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': _email.text.trim(),
              'password': _password.text,
              'code': _code.text.trim(),
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      if (response.statusCode == 401) {
        throw Exception(
          'Check your email, password and authenticator code, or try again later.',
        );
      }
      if (response.statusCode != 200) {
        throw Exception('Admin login is unavailable. Try again later.');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final token = data['access_token'] as String;
      _password.clear();
      _code.clear();
      Navigator.of(context).pushReplacement<void, void>(
        MaterialPageRoute(
          builder: (_) => _AdminDashboard(
            token: token,
            canReviewDrivers: data['can_review_drivers'] == true,
            canManagePricing: data['can_manage_pricing'] == true,
          ),
        ),
      );
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } catch (_) {
      if (mounted) setState(() => _error = 'Admin login is unavailable.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Admin sign-in')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _email,
                    enabled: !_busy,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(labelText: 'Admin email'),
                    validator: (value) => (value ?? '').trim().isEmpty
                        ? 'Enter your email.'
                        : null,
                  ),
                  TextFormField(
                    controller: _password,
                    enabled: !_busy,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    autofillHints: const [AutofillHints.password],
                    decoration: const InputDecoration(labelText: 'Password'),
                    validator: (value) =>
                        (value ?? '').isEmpty ? 'Enter your password.' : null,
                    onFieldSubmitted: (_) => _signIn(),
                  ),
                  TextFormField(
                    controller: _code,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: 'Authenticator code',
                    ),
                    validator: (value) =>
                        RegExp(r'^[0-9]{6}$').hasMatch(value?.trim() ?? '')
                        ? null
                        : 'Enter the six-digit code.',
                    onFieldSubmitted: (_) => _signIn(),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy ? null : _signIn,
                    child: Text(_busy ? 'Signing in…' : 'Sign in'),
                  ),
                  if (_error case final error?)
                    Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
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

class _AdminDashboard extends StatefulWidget {
  const _AdminDashboard({
    required this.token,
    required this.canReviewDrivers,
    required this.canManagePricing,
  });

  final String token;
  final bool canReviewDrivers;
  final bool canManagePricing;

  @override
  State<_AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<_AdminDashboard> {
  bool _leaving = false;

  Future<void> _signOut() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    try {
      await http
          .post(
            _adminEndpoint('logout'),
            headers: {'Authorization': 'Bearer ${widget.token}'},
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // The token is held only by this screen and expires on the server.
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _open(Widget screen) {
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _signOut();
    },
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Admin dashboard'),
        automaticallyImplyLeading: false,
        actions: [
          TextButton(
            onPressed: _leaving ? null : _signOut,
            child: const Text('Sign out'),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.canManagePricing)
              ListTile(
                title: const Text('Manage fares'),
                leading: const Icon(Icons.price_change_outlined),
                onTap: _leaving
                    ? null
                    : () =>
                          _open(AdminPricingScreen(api: RideApi(widget.token))),
              ),
            if (widget.canManagePricing)
              ListTile(
                title: const Text('Daily driver report'),
                leading: const Icon(Icons.summarize_outlined),
                onTap: _leaving
                    ? null
                    : () => _open(
                        AdminDriverReportScreen(api: RideApi(widget.token)),
                      ),
              ),
            if (widget.canReviewDrivers)
              ListTile(
                title: const Text('Driver applications'),
                leading: const Icon(Icons.badge_outlined),
                onTap: _leaving
                    ? null
                    : () => _open(AdminApplicationsScreen(token: widget.token)),
              ),
          ],
        ),
      ),
    ),
  );
}
