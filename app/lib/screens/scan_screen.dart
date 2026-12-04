import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../services/extraction_service.dart';

/// Entry point for receipt scanning: camera capture or gallery pick,
/// then extraction and the review screen.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _extraction = ExtractionService();
  final _picker = ImagePicker();
  bool _busy = false;
  String? _status;

  Future<void> _capture({required ImageSource source}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 85,
      );
      if (picked == null) return; // user cancelled
      setState(() => _status = 'Reading receipt…');
      final result = await _extraction.extractReceipt(picked.path);
      if (!mounted) return;
      context.pushNamed('review', extra: result);
    } on ExtractionException catch (e) {
      if (mounted) setState(() => _status = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'Could not process image: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan receipt'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(
                Icons.document_scanner,
                size: 72,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 24),
              Text(
                'Scan a physical receipt, a DuitNow confirmation, '
                'or pick a screenshot from your gallery.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: 32),
              FilledButton.icon(
                onPressed: _busy ? null : () => _capture(source: ImageSource.camera),
                icon: const Icon(Icons.photo_camera),
                label: const Text('Take photo'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _capture(source: ImageSource.gallery),
                icon: const Icon(Icons.photo_library),
                label: const Text('Choose from gallery'),
              ),
              const SizedBox(height: 24),
              if (_busy)
                const Column(
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 12),
                  ],
                ),
              if (_status != null)
                Text(
                  _status!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
