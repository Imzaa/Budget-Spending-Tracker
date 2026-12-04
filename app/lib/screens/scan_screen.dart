import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/db_scope.dart';
import '../services/device_service.dart';
import '../services/receipt_ocr_pipeline.dart';
import 'transaction_form_screen.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _picker = ImagePicker();
  Uint8List? _imageBytes;
  String _mimeType = 'image/jpeg';
  bool _extracting = false;
  bool _onDeviceOnly = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    DeviceService.instance.getOnDeviceOcrOnly().then((v) {
      if (mounted) setState(() => _onDeviceOnly = v);
    });
  }

  String _guessMimeType(String? pathOrName) {
    final lower = (pathOrName ?? '').toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  Future<void> _pickAndExtract(
    BudgetRepository repo,
    ImageSource source,
  ) async {
    setState(() => _error = null);
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      final mime = picked.mimeType ?? _guessMimeType(picked.name);
      if (!mounted) return;
      setState(() {
        _imageBytes = bytes;
        _mimeType = mime;
      });
      await _runExtraction(repo, bytes, mime);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Could not pick image: $e');
    }
  }

  Future<void> _runExtraction(
    BudgetRepository repo,
    Uint8List bytes,
    String mimeType, {
    bool forceCloud = false,
  }) async {
    setState(() {
      _extracting = true;
      _error = null;
    });
    try {
      final extracted = await ReceiptOcrPipeline.process(
        repo: repo,
        bytes: bytes,
        mimeType: mimeType,
        forceCloud: forceCloud,
      );
      if (!mounted) return;
      final saved = await openTransactionForm(
        context,
        repo: repo,
        extracted: extracted,
        sourceChannel: 'CAMERA',
      );
      if (saved == true && mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Extraction failed: $e';
      });
    } finally {
      if (mounted) setState(() => _extracting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = DatabaseScope.maybeOf(context);
    if (repo == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Scan Receipt / DuitNow')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      if (_imageBytes != null)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.memory(
                            _imageBytes!,
                            height: 260,
                            fit: BoxFit.contain,
                          ),
                        )
                      else ...[
                        const Icon(Icons.document_scanner_outlined, size: 64),
                        const SizedBox(height: 12),
                        Text(
                          'Scan a physical receipt or DuitNow / bank transfer screenshot',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _onDeviceOnly
                              ? 'Privacy mode: On-device ML Kit OCR only (images never leave your phone).'
                              : 'On-device ML Kit OCR runs first (free & offline), with Gemini Cloud AI fallback for tricky receipts.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_extracting) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                const Text(
                  'Scanning receipt & detecting merchant / DuitNow details...',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
              ],
              if (_error != null) ...[
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(_error!),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (!kIsWeb) ...[
                FilledButton.icon(
                  onPressed: _extracting
                      ? null
                      : () => _pickAndExtract(repo, ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Take Receipt Photo'),
                ),
                const SizedBox(height: 10),
              ],
              FilledButton.tonalIcon(
                onPressed: _extracting
                    ? null
                    : () => _pickAndExtract(repo, ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Upload Receipt / DuitNow Screenshot'),
              ),
              if (_imageBytes != null && !_extracting) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () =>
                      _runExtraction(repo, _imageBytes!, _mimeType),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Re-scan'),
                ),
                if (!_onDeviceOnly) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => _runExtraction(
                      repo,
                      _imageBytes!,
                      _mimeType,
                      forceCloud: true,
                    ),
                    icon: const Icon(Icons.auto_awesome),
                    label: const Text('Enhance with Gemini Cloud AI'),
                  ),
                ],
              ],
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 8),
              if (!kIsWeb) ...[
                FilledButton.tonalIcon(
                  onPressed: _extracting
                      ? null
                      : () => context.pushNamed('qr-scanner'),
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Scan DuitNow QR at counter'),
                ),
                const SizedBox(height: 10),
              ],
              TextButton.icon(
                onPressed: _extracting
                    ? null
                    : () async {
                        final saved = await openTransactionForm(
                          context,
                          repo: repo,
                        );
                        if (saved == true && context.mounted) {
                          Navigator.of(context).pop();
                        }
                      },
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Enter transaction manually instead'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
