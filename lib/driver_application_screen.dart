import 'account_menu.dart';
import 'driver_document_api.dart';
import 'ride_api.dart';
import 'ride_screen.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorSchemeSeed: const Color(0xFF087F5B),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
      ),
    ),
    home: const DriverApplicationScreen(),
  ),
);

class DriverApplicationScreen extends StatefulWidget {
  final String? accessToken;
  const DriverApplicationScreen({super.key, this.accessToken});
  @override
  State<DriverApplicationScreen> createState() => _DriverFormState();
}

class _DriverFormState extends State<DriverApplicationScreen> {
  final _uploading = <String>{};
  final _uploadedFiles = <String, PlatformFile>{};
  final _uploadErrors = <String, String>{};
  Set<String> _savedDocumentTypes = {};

  bool _hasSavedDocument(String name) =>
      _savedDocumentTypes.contains(driverDocumentTypes[name]);

  String documentStatus(String name) {
    final file = selectedDocuments[name];
    if (file == null) {
      return _hasSavedDocument(name) ? 'Already uploaded' : 'No file selected';
    }
    if (_uploading.contains(name)) return '${file.name} | Uploading...';
    final error = _uploadErrors[name];
    if (error != null) return '${file.name} | $error';
    if (identical(_uploadedFiles[name], file)) {
      return '${file.name} | Uploaded';
    }
    return '${file.name} | Selected, not uploaded';
  }

  Future<void> uploadDocument(String name) async {
    final file = selectedDocuments[name];
    if (file == null || _uploading.contains(name)) return;
    setState(() {
      _uploading.add(name);
      _uploadErrors.remove(name);
    });
    try {
      final token = widget.accessToken;
      final type = driverDocumentTypes[name];
      if (token == null || token.isEmpty) {
        throw Exception('Please sign in before uploading.');
      }
      if (type == null) throw Exception('Unknown document.');
      final bytes = await readDriverDocument(file);
      await uploadDriverDocument(token: token, type: type, bytes: bytes);
      if (mounted) setState(() => _uploadedFiles[name] = file);
    } catch (e) {
      if (mounted) setState(() => _uploadErrors[name] = e.toString());
    } finally {
      if (mounted) setState(() => _uploading.remove(name));
    }
  }

  final selectedDocuments = <String, PlatformFile>{};
  Future<void> pickDocument(String name) async {
    try {
      final result = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'pdf'],
      );
      if (!mounted || result == null) return;
      setState(() {
        selectedDocuments[name] = result;
        _uploadErrors.remove(name);
        _uploadedFiles.remove(name);
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not select file. Try again.')),
      );
    }
  }

  final form = GlobalKey<FormState>();
  static const labels = {
    'full_name': 'Full name',
    'date_of_birth': 'Date of birth',
    'cnic_number': 'CNIC number',
    'cnic_expiry': 'CNIC expiry',
    'license_number': 'Licence number',
    'license_category': 'Licence category',
    'license_expiry': 'Licence expiry',
    'vehicle_registration_number': 'Registration number',
    'vehicle_make_model': 'Make and model',
    'vehicle_colour': 'Colour',
    'city': 'City',
  };
  final fields = {for (final key in labels.keys) key: TextEditingController()};
  static const vehicles = {
    'bike': 'Bike',
    'rickshaw': 'Rickshaw',
    'non_ac_car': 'Car without AC',
    'ac_car': 'Car with AC',
    'loader_rickshaw': 'Loader rickshaw',
    'shehzore': 'Shehzore',
  };
  bool lifetime = false, licenceBack = false;
  bool extraPages = false, owned = true;
  String vehicle = 'bike';

  Future<DriverApplicationStatus>? _applicationStatus;

  @override
  void initState() {
    super.initState();
    final token = widget.accessToken;
    if (token != null && token.isNotEmpty) {
      _applicationStatus = _loadApplication(token);
    }
  }

  Future<DriverApplicationStatus> _loadApplication(String token) async {
    final application = await fetchDriverApplicationStatus(token);
    if (!mounted ||
        (application.status != 'draft' && application.status != 'rejected')) {
      return application;
    }
    final details = application.details;
    for (final field in fields.entries) {
      final value = details[field.key];
      field.value.text = value is String ? value : '';
    }
    lifetime = details['cnic_lifetime'] == true;
    licenceBack = details['license_back_has_details'] == true;
    extraPages = details['registration_has_extra_pages'] == true;
    owned = details['vehicle_owned_by_driver'] != false;
    final vehicleType = details['vehicle_type'];
    vehicle = vehicleType is String && vehicles.containsKey(vehicleType)
        ? vehicleType
        : 'bike';
    _savedDocumentTypes = application.uploadedDocumentTypes;
    return application;
  }

  void _retryStatus() {
    final status = _loadApplication(widget.accessToken!);
    setState(() {
      _applicationStatus = status;
    });
  }

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  DateTime get today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  String iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  bool isDate(String key) => key == 'date_of_birth' || key.endsWith('_expiry');

  String? check(String key, String? value) {
    final text = (value ?? '').trim();
    if (key == 'cnic_number') {
      return RegExp(r'^[0-9]{13}$').hasMatch(text)
          ? null
          : 'Enter 13 digits without dashes';
    }
    if (isDate(key)) {
      final date = DateTime.tryParse(text);
      if (date == null || iso(date) != text) {
        return 'Use YYYY-MM-DD or select a date';
      }
      if (key == 'date_of_birth') {
        var age = today.year - date.year;
        if (today.month < date.month ||
            (today.month == date.month && today.day < date.day)) {
          age--;
        }
        return age < 18 ? 'Minimum driver age is 18' : null;
      }
      return date.isBefore(today) ? 'Document has expired' : null;
    }
    if (text.length < 2) return 'Enter at least 2 characters';
    if (key == 'vehicle_colour' && text.length > 40) {
      return 'Maximum 40 characters';
    }
    if (key == 'city' && text.length > 80) {
      return 'Maximum 80 characters';
    }
    return null;
  }

  Future<void> pickDate(String key) async {
    final birth = key == 'date_of_birth';
    final first = DateTime(1900);
    final last = birth ? today : DateTime(2200, 12, 31);
    var initial =
        DateTime.tryParse(fields[key]!.text) ??
        (birth ? DateTime(today.year - 25, 1, 1) : today);
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
    );
    if (!mounted || picked == null) return;
    fields[key]!.text = iso(picked);
  }

  Widget input(String key) {
    final cnic = key == 'cnic_number';
    final date = isDate(key);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        key: ValueKey(key),
        controller: fields[key],
        keyboardType: cnic
            ? TextInputType.number
            : date
            ? TextInputType.datetime
            : TextInputType.text,
        inputFormatters: cnic
            ? [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(13),
              ]
            : null,
        decoration: InputDecoration(
          labelText: labels[key],
          hintText: date ? 'YYYY-MM-DD' : null,
          helperText: cnic ? '13 digits, without dashes' : null,
          suffixIcon: date
              ? IconButton(
                  onPressed: () => pickDate(key),
                  icon: const Icon(Icons.calendar_month),
                )
              : null,
        ),
        validator: (value) => check(key, value),
      ),
    );
  }

  Widget heading(String title) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 14),
    child: Text(title, style: Theme.of(context).textTheme.titleLarge),
  );

  Widget toggle(String title, bool value, ValueChanged<bool> update) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        value: value,
        onChanged: (next) => setState(() => update(next)),
      );

  List<String> get documents => [
    'CNIC front',
    'CNIC back',
    'Driving licence front',
    'Vehicle registration',
    'Driver selfie',
    'Vehicle front photo',
    'Vehicle rear photo',
    if (licenceBack) 'Driving licence back',
    if (extraPages) 'Registration extra pages',
    if (!owned) 'Vehicle owner authorization',
  ];

  Map<String, dynamic> applicationDetails() => {
    for (final entry in fields.entries) entry.key: entry.value.text.trim(),
    'cnic_lifetime': lifetime,
    'cnic_expiry': lifetime ? null : fields['cnic_expiry']!.text.trim(),
    'license_back_has_details': licenceBack,
    'registration_has_extra_pages': extraPages,
    'vehicle_owned_by_driver': owned,
    'vehicle_type': vehicle,
  };

  bool _submitting = false;
  String? _submissionMessage;

  String? get submissionProblem {
    if (widget.accessToken?.trim().isNotEmpty != true) {
      return 'Please sign in before submitting.';
    }
    if (_uploading.isNotEmpty) return 'Wait for uploads to finish.';
    final missing = documents.where((name) {
      final file = selectedDocuments[name];
      return file == null
          ? !_hasSavedDocument(name)
          : !identical(_uploadedFiles[name], file);
    }).toList();
    if (missing.isNotEmpty) {
      return 'Upload these documents first: ${missing.join(', ')}';
    }
    return null;
  }

  Future<void> submitApplication() async {
    if (_submitting) return;
    if (!form.currentState!.validate()) return;
    final problem = submissionProblem;
    if (problem != null) {
      setState(() => _submissionMessage = problem);
      return;
    }
    final details = applicationDetails();
    setState(() {
      _submitting = true;
      _submissionMessage = null;
    });
    try {
      await submitDriverApplication(widget.accessToken!, details);
      if (!mounted) return;
      setState(() {
        _applicationStatus = Future.value((
          status: 'pending',
          rejectionReason: null,
          details: const <String, dynamic>{},
          uploadedDocumentTypes: const <String>{},
        ));
        _submissionMessage = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submissionMessage = 'Could not confirm submission: $e';
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void review() {
    if (!form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Review application'),
        content: SingleChildScrollView(
          child: Text(
            'Name: ${fields['full_name']!.text.trim()}\n'
            'Vehicle: ${vehicles[vehicle]}\n'
            'City: ${fields['city']!.text.trim()}\n\n'
            '${documents.length} documents required:\n\n'
            '${documents.join('\n')}\n\n'
            'Review your details before submitting.',
          ),
        ),
        actions: [
          FilledButton(
            onPressed: _submitting
                ? null
                : () {
                    Navigator.of(context).pop();
                    submitApplication();
                  },
            child: const Text('Submit application'),
          ),

          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Back to form'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_submitting) {
      return _statusScreen('Submitting application...', loading: true);
    }

    final status = _applicationStatus;
    if (status == null) return _buildForm();

    return FutureBuilder<DriverApplicationStatus>(
      future: status,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return _statusScreen('Checking application status...', loading: true);
        }
        if (snapshot.hasError) {
          return _statusScreen(
            'Could not check application status. ${snapshot.error}',
            actionLabel: 'Retry',
            onAction: _retryStatus,
          );
        }
        final application = snapshot.requireData;
        switch (application.status) {
          case 'pending':
            return _statusScreen(
              'Application submitted. Awaiting manual review.',
              actionLabel: 'Check status',
              onAction: _retryStatus,
            );
          case 'approved':
            return _statusScreen(
              'Application approved.',
              actionLabel: 'View available rides',
              onAction: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute<void>(
                  builder: (_) => RideScreen(
                    api: RideApi(widget.accessToken!),
                    driver: true,
                  ),
                ),
              ),
            );
          case 'draft':
            return _buildForm();
          case 'rejected':
            return _buildForm(
              rejected: true,
              rejectionReason: application.rejectionReason,
            );
          default:
            return _statusScreen(
              'Unknown application status.',
              actionLabel: 'Retry',
              onAction: _retryStatus,
            );
        }
      },
    );
  }

  Widget _statusScreen(
    String message, {
    bool loading = false,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Driver application'),
          actions: _accountActions(),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading) const CircularProgressIndicator(),
                const SizedBox(height: 20),
                Text(message, textAlign: TextAlign.center),
                if (actionLabel != null)
                  TextButton(onPressed: onAction, child: Text(actionLabel)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _accountActions() {
    final token = widget.accessToken;
    return [
      if (token != null && token.trim().isNotEmpty)
        AccountMenu(api: RideApi(token)),
    ];
  }

  Widget _buildForm({bool rejected = false, String? rejectionReason}) {
    return Scaffold(
      bottomNavigationBar: _submissionMessage == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_submissionMessage!, textAlign: TextAlign.center),
              ),
            ),

      backgroundColor: const Color(0xFFF4F7F6),
      appBar: AppBar(
        title: const Text('AMAN DRIVE'),
        actions: _accountActions(),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Form(
                key: form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Driver application',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Complete your profile and review your documents.',
                    ),
                    if (rejected) ...[
                      const SizedBox(height: 16),
                      Card(
                        child: ListTile(
                          title: const Text('Application rejected'),
                          subtitle: Text(
                            rejectionReason ?? 'Update your application and submit it for review again.',
                          ),
                        ),
                      ),
                    ],
                    heading('Personal details'),
                    input('full_name'),
                    input('date_of_birth'),
                    input('cnic_number'),
                    toggle(
                      'Lifetime CNIC',
                      lifetime,
                      (value) => lifetime = value,
                    ),
                    if (!lifetime) input('cnic_expiry'),
                    heading('Driving licence'),
                    input('license_number'),
                    input('license_category'),
                    input('license_expiry'),
                    toggle(
                      'Licence has details on the back',
                      licenceBack,
                      (value) => licenceBack = value,
                    ),
                    heading('Vehicle details'),
                    DropdownButtonFormField<String>(
                      initialValue: vehicle,
                      decoration: const InputDecoration(
                        labelText: 'Vehicle type',
                      ),
                      items: vehicles.entries
                          .map(
                            (entry) => DropdownMenuItem<String>(
                              value: entry.key,
                              child: Text(entry.value),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => vehicle = value);
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                    input('vehicle_registration_number'),
                    input('vehicle_make_model'),
                    input('vehicle_colour'),
                    input('city'),
                    toggle(
                      'Registration has extra pages',
                      extraPages,
                      (value) => extraPages = value,
                    ),
                    toggle(
                      'I own this vehicle',
                      owned,
                      (value) => owned = value,
                    ),
                    heading('Documents to prepare'),
                    ...documents.map(
                      (document) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.description_outlined),
                        title: Text(document),
                        subtitle: Text(documentStatus(document)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Select file',
                              icon: const Icon(Icons.attach_file),
                              onPressed: _uploading.contains(document)
                                  ? null
                                  : () => pickDocument(document),
                            ),
                            IconButton(
                              tooltip: 'Upload file',
                              icon: const Icon(Icons.cloud_upload_outlined),
                              onPressed:
                                  _uploading.contains(document) ||
                                      selectedDocuments[document] == null
                                  ? null
                                  : () => uploadDocument(document),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: review,
                      child: const Padding(
                        padding: EdgeInsets.all(14),
                        child: Text('Review application'),
                      ),
                    ),
                    const SizedBox(height: 24),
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
