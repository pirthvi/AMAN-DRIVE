import 'dart:async';

import 'admin_sign_in_screen.dart';
import 'phone_screen.dart';

import 'package:flutter/material.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AMAN DRIVE',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF087F5B)),
        useMaterial3: true,
      ),
      home: const _StartupScreen(),
    );
  }
}

class _StartupScreen extends StatefulWidget {
  const _StartupScreen();

  @override
  State<_StartupScreen> createState() => _StartupScreenState();
}

class _StartupScreenState extends State<_StartupScreen> {
  Timer? _timer;
  bool _showLogo = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _timer = Timer(const Duration(seconds: 1), () {
        setState(() => _showLogo = false);
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_showLogo) return const WelcomeScreen();

    return Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Image.asset(
            'assets/images/aman_drive_logo.png',
            width: 380,
            fit: BoxFit.contain,
            semanticLabel: 'AMAN DRIVE',
          ),
        ),
      ),
    );
  }
}

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  String? selectedRole;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F8F6),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(
                    Icons.local_taxi_rounded,
                    size: 88,
                    color: Color(0xFF087F5B),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'AMAN DRIVE',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF075E45),
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Your journey starts here',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18),
                  ),
                  const SizedBox(height: 40),
                  const Text(
                    'Choose how you want to continue',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  roleButton('Customer', Icons.person_outline),
                  const SizedBox(height: 14),
                  roleButton('Driver', Icons.drive_eta_outlined),
                  const SizedBox(height: 24),
                  TextButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => const AdminSignInScreen(),
                      ),
                    ),
                    child: const Text('Admin sign-in'),
                  ),
                  if (selectedRole != null)
                    Text(
                      '$selectedRole selected',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFF075E45),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget roleButton(String role, IconData icon) {
    return OutlinedButton.icon(
      onPressed: () {
        setState(() => selectedRole = role);
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => PhoneScreen(role: role)),
        );
      },
      icon: Icon(icon),
      label: Text('Continue as $role'),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 20),
        backgroundColor: selectedRole == role
            ? const Color(0xFFD8F3DC)
            : Colors.white,
        foregroundColor: const Color(0xFF075E45),
        textStyle: const TextStyle(fontSize: 18),
      ),
    );
  }
}
