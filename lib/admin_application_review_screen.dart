import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'admin_driver_api.dart';
import 'driver_document_api.dart';

class AdminApplicationReviewScreen extends StatefulWidget {
  const AdminApplicationReviewScreen({
    super.key,
    required this.api,
    required this.driverId,
  });

  final AdminDriverApi api;
  final int driverId;

  @override
  State<AdminApplicationReviewScreen> createState() =>
      _AdminApplicationReviewScreenState();
}

class _AdminApplicationReviewScreenState
    extends State<AdminApplicationReviewScreen> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  late Future<Map<String, dynamic>> _application;
  bool _documentsReviewed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _application = widget.api.application(widget.driverId);
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _refresh() {
    final application = widget.api.application(widget.driverId);
    setState(() {
      _application = application;
      _documentsReviewed = false;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openDocument(String type, String label) async {
    final response = await widget.api.document(widget.driverId, type);
    if (!mounted) return;
    final mime = response.headers['content-type']?.split(';').first;
    if (mime == 'application/pdf') {
      await FilePicker.saveFile(
        fileName: '$type.pdf',
        bytes: response.bodyBytes,
        mimeType: 'application/pdf',
      );
      return;
    }
    if (mime != 'image/jpeg' && mime != 'image/png') {
      throw Exception('Unsupported document type.');
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(label),
        content: InteractiveViewer(
          child: Image.memory(
            response.bodyBytes,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Text('Could not display image.'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _review(String decision, int revision) {
    if (!_form.currentState!.validate()) return;
    _run(() async {
      await widget.api.review(
        widget.driverId,
        decision: decision,
        reason: _reason.text.trim(),
        documentsReviewed: _documentsReviewed,
        revision: revision,
      );
      if (mounted) Navigator.of(context).pop();
    });
  }

  String _label(String key) {
    final text = key.replaceAll('_', ' ');
    return '${text[0].toUpperCase()}${text.substring(1)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Review driver application'),
        actions: [
          IconButton(
            onPressed: _busy ? null : _refresh,
            tooltip: 'Refresh application',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: FutureBuilder<Map<String, dynamic>>(
          future: _application,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: Text('Could not load application. ${snapshot.error}'),
              );
            }
            return _buildApplication(snapshot.requireData);
          },
        ),
      ),
    );
  }

  Widget _buildApplication(Map<String, dynamic> application) {
    final details = application['details'] as Map<String, dynamic>;
    final uploaded = (application['uploaded_documents'] as List).cast<String>();
    final status = application['status'] as String;
    final revision = application['revision'] as int;
    final documentLabels = {
      for (final entry in driverDocumentTypes.entries) entry.value: entry.key,
    };
    return Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (_busy) const LinearProgressIndicator(),
          ListTile(title: const Text('Status'), subtitle: Text(_label(status))),
          for (final entry in details.entries)
            if (entry.value != null && entry.key.isNotEmpty)
              ListTile(
                title: Text(_label(entry.key)),
                subtitle: Text(switch (entry.value) {
                  true => 'Yes',
                  false => 'No',
                  final value => value.toString(),
                }),
              ),
          Text('Documents', style: Theme.of(context).textTheme.titleLarge),
          if (uploaded.isEmpty) const Text('No documents uploaded.'),
          for (final type in uploaded)
            ListTile(
              title: Text(documentLabels[type] ?? _label(type)),
              trailing: TextButton(
                onPressed: _busy
                    ? null
                    : () => _run(
                        () => _openDocument(
                          type,
                          documentLabels[type] ?? _label(type),
                        ),
                      ),
                child: const Text('Open document'),
              ),
            ),
          if (status == 'pending') ...[
            const SizedBox(height: 24),
            TextFormField(
              controller: _reason,
              enabled: !_busy,
              maxLength: 500,
              decoration: const InputDecoration(labelText: 'Review reason'),
              validator: (value) => (value ?? '').trim().length < 3
                  ? 'Enter a review reason of at least 3 characters.'
                  : null,
            ),
            CheckboxListTile(
              title: const Text('I reviewed the documents'),
              value: _documentsReviewed,
              onChanged: _busy
                  ? null
                  : (value) =>
                        setState(() => _documentsReviewed = value == true),
            ),
            Wrap(
              spacing: 12,
              children: [
                FilledButton(
                  onPressed: _busy || !_documentsReviewed
                      ? null
                      : () => _review('approved', revision),
                  child: const Text('Approve application'),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : () => _review('rejected', revision),
                  child: const Text('Reject application'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
