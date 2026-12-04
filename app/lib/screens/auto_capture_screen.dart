import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/db_scope.dart';
import '../data/models.dart';
import '../services/android_ime_guard.dart';
import '../services/device_service.dart';
import '../services/merchant_categorizer.dart';
import '../services/notification_capture_service.dart';
import '../services/statement_parser.dart';
import 'transaction_form_screen.dart';

/// F2 Auto-Detection of Online Payments:
/// 1. Android Notification Listener (opt-in) for Maybank, CIMB, TNG, GXBank, Grab, Shopee.
/// 2. Email Notification Parsing (inbound webhook + manual email paste parser).
/// 3. Share Sheet (enabled globally for images from banking/e-wallet apps).
class AutoCaptureScreen extends StatefulWidget {
  const AutoCaptureScreen({super.key});

  @override
  State<AutoCaptureScreen> createState() => _AutoCaptureScreenState();
}

class _AutoCaptureScreenState extends State<AutoCaptureScreen> {
  final _emailTextCtrl = TextEditingController();
  final _emailFromCtrl = TextEditingController();
  bool _notifEnabled = false;
  bool _notifGranted = false;
  bool _draining = false;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  @override
  void dispose() {
    _emailTextCtrl.dispose();
    _emailFromCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadStatus() async {
    final enabled = await DeviceService.instance.getNotifListenerEnabled();
    final granted = await NotificationCaptureService.isPermissionGranted();
    if (!mounted) return;
    setState(() {
      _notifEnabled = enabled;
      _notifGranted = granted;
    });
  }

  Future<void> _toggleNotifListener(bool value) async {
    await DeviceService.instance.setNotifListenerEnabled(value);
    if (value && !_notifGranted) {
      await NotificationCaptureService.openPermissionSettings();
    }
    await _loadStatus();
  }

  Future<void> _drainNotifications(BudgetRepository repo) async {
    setState(() => _draining = true);
    try {
      final count = await NotificationCaptureService.drainAndProcess(repo);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count > 0
                ? 'Captured $count new payment notification(s) for review.'
                : 'No new payment notifications in queue.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _draining = false);
    }
  }

  Future<void> _parseEmailAndOpenForm(BudgetRepository repo) async {
    final body = _emailTextCtrl.text.trim();
    if (body.isEmpty) return;

    final parsed = statementParser.parseNotificationEmailText(
      body,
      from: _emailFromCtrl.text.trim(),
    );
    if (parsed == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not find an RM / MYR amount in that email text.'),
        ),
      );
      return;
    }

    final extracted = ExtractedReceipt(
      kind: 'PAYMENT_CONFIRMATION',
      amountMyr: parsed.amountMyr,
      suggestedType: parsed.direction,
      confidence: 0.9,
      merchantOrCounterparty: parsed.merchant,
      occurredAt: DateTime.now(),
      referenceId: parsed.referenceId,
      sourceInstitution: parsed.institution,
      paymentMethod: parsed.paymentMethod,
      suggestedCategory: parsed.direction == 'INCOME'
          ? 'SALARY'
          : MerchantCategorizer.suggestCategory(
              parsed.merchant,
              fallback: 'OTHER',
            ),
      ocrRawText: body,
      ocrEngine: 'EMAIL',
      rawJson: '{}',
    );

    final saved = await openTransactionForm(
      context,
      repo: repo,
      extracted: extracted,
      sourceChannel: 'EMAIL',
    );
    if (saved == true && mounted) {
      _emailTextCtrl.value = TextEditingValue.empty;
      _emailFromCtrl.value = TextEditingValue.empty;
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = DatabaseScope.maybeOf(context);
    if (repo == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Auto-Capture Payments'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 48),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '1. Android Bank Notification Listener (F2)',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  if (!NotificationCaptureService.isSupported)
                    const Text(
                      'iOS / Web does not allow reading notifications from other banking apps. Use Email Auto-Capture, Share Sheet, or Statement Import instead.',
                    )
                  else ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Listen for bank & e-wallet alerts'),
                      subtitle: Text(
                        _notifGranted
                            ? 'Android Notification Access granted'
                            : 'Requires Android Notification Access permission',
                      ),
                      value: _notifEnabled,
                      onChanged: _toggleNotifListener,
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () async {
                            await NotificationCaptureService
                                .openPermissionSettings();
                            await _loadStatus();
                          },
                          icon: const Icon(Icons.security, size: 18),
                          label: const Text('Notification Settings'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: _draining
                              ? null
                              : () => _drainNotifications(repo),
                          icon: const Icon(Icons.sync, size: 18),
                          label: Text(
                            _draining ? 'Checking...' : 'Check Queue Now',
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '2. Email Alert Parser (Maybank2u, TNG, Grab, Shopee, FPX)',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Paste any bank/e-wallet confirmation email below to extract the transaction on-device, or forward alerts to your Supabase `email-webhook` endpoint for automatic background logging.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _emailFromCtrl,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    enableInlinePrediction: false,
                    smartDashesType: SmartDashesType.disabled,
                    smartQuotesType: SmartQuotesType.disabled,
                    inputFormatters: [
                      AntiResurrectionInputFormatter.forController(
                        _emailFromCtrl,
                      ),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Sender / Subject (optional)',
                      hintText: 'e.g. noreply@maybank2u.com.my',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _emailTextCtrl,
                    maxLines: 5,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    enableInlinePrediction: false,
                    smartDashesType: SmartDashesType.disabled,
                    smartQuotesType: SmartQuotesType.disabled,
                    inputFormatters: [
                      AntiResurrectionInputFormatter.forController(
                        _emailTextCtrl,
                      ),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Paste bank / e-wallet email body',
                      hintText:
                          'e.g. You have paid RM18.50 to ZUS COFFEE via DuitNow QR ref: DN987654',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => _parseEmailAndOpenForm(repo),
                    icon: const Icon(Icons.mark_email_read_outlined),
                    label: const Text('Parse Email & Review'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Card(
            child: ListTile(
              leading: Icon(Icons.ios_share),
              title: Text('3. Share-to-App Receipt Capture'),
              subtitle: Text(
                'After any online transfer in MAE, CIMB OCTO, TNG eWallet, or GXBank, tap Share Receipt → Budget Tracking to extract and log immediately.',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
