import 'package:flutter/material.dart';

import 'ride_api.dart';

class AccountMenu extends StatefulWidget {
  const AccountMenu({super.key, required this.api});

  final RideApi api;

  @override
  State<AccountMenu> createState() => _AccountMenuState();
}

class _AccountMenuState extends State<AccountMenu> {
  bool _busy = false;

  Future<void> _requestDeletion() async {
    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Request account deletion?'),
          content: const Text(
            'This sends a request for review. If you use both Customer and '
            'Driver with this account, the request covers both.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Submit request'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await widget.api.requestAccountDeletion();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Deletion request is pending review.')),
      );
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not confirm the request. Please try again.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      enabled: !_busy,
      tooltip: 'Account options',
      onSelected: (_) => _requestDeletion(),
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'delete', child: Text('Request account deletion')),
      ],
    );
  }
}
