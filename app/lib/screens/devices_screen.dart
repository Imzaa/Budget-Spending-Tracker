import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db_scope.dart';
import '../data/models.dart';
import '../services/device_service.dart';

/// F5 Multi-Device Management Screen: shows all devices synced with this account.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  String? _currentDeviceId;

  @override
  void initState() {
    super.initState();
    DeviceService.instance.getDeviceId().then((id) {
      if (mounted) setState(() => _currentDeviceId = id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final repo = DatabaseScope.maybeOf(context);
    if (repo == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Connected Devices'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: StreamBuilder<List<DeviceModel>>(
        stream: repo.watchDevices(),
        builder: (context, snap) {
          final devices = snap.data ?? const <DeviceModel>[];
          if (devices.isEmpty) {
            return const Center(
              child: Text('No synced devices registered yet.'),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: devices.length,
            itemBuilder: (context, index) {
              final d = devices[index];
              final isThisDevice =
                  _currentDeviceId != null && d.deviceId == _currentDeviceId;
              return Card(
                child: ListTile(
                  leading: Icon(
                    d.platform == 'Web'
                        ? Icons.language
                        : d.platform == 'iOS' || d.platform == 'Android'
                            ? Icons.smartphone
                            : Icons.laptop,
                  ),
                  title: Text(
                    isThisDevice ? '${d.deviceName} (This device)' : d.deviceName,
                  ),
                  subtitle: Text(
                    '${d.platform} · Last synced ${DateFormat('d MMM yyyy, HH:mm').format(d.lastSyncAt)}',
                  ),
                  trailing: isThisDevice
                      ? null
                      : IconButton(
                          tooltip: 'Remove device',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => repo.softDeleteDevice(d.id),
                        ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
