import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Persists device identity (`device_id` for F5 last-write-wins sync)
/// and user privacy/auto-capture preferences locally.
class DeviceService {
  DeviceService._();

  static final DeviceService instance = DeviceService._();

  static const _keyDeviceId = 'budget_tracking_device_id';
  static const _keyOnDeviceOcrOnly = 'pref_on_device_ocr_only';
  static const _keyBackupReceiptsToCloud = 'pref_backup_receipts_cloud';
  static const _keyNotifListenerEnabled = 'pref_android_notif_listener';

  String? _cachedDeviceId;

  Future<String> getDeviceId() async {
    if (_cachedDeviceId != null) return _cachedDeviceId!;
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_keyDeviceId);
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
      await prefs.setString(_keyDeviceId, id);
    }
    _cachedDeviceId = id;
    return id;
  }

  String get platformName {
    if (kIsWeb) return 'Web';
    if (Platform.isAndroid) return 'Android';
    if (Platform.isIOS) return 'iOS';
    if (Platform.isWindows) return 'Windows';
    if (Platform.isMacOS) return 'macOS';
    if (Platform.isLinux) return 'Linux';
    return 'Device';
  }

  String get deviceName {
    if (kIsWeb) return 'Web Browser';
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty && host != 'localhost') {
        return '$platformName ($host)';
      }
    } catch (_) {}
    return '$platformName Device';
  }

  Future<bool> getOnDeviceOcrOnly() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyOnDeviceOcrOnly) ?? false;
  }

  Future<void> setOnDeviceOcrOnly(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyOnDeviceOcrOnly, value);
  }

  Future<bool> getBackupReceiptsToCloud() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyBackupReceiptsToCloud) ?? true;
  }

  Future<void> setBackupReceiptsToCloud(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyBackupReceiptsToCloud, value);
  }

  Future<bool> getNotifListenerEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyNotifListenerEnabled) ?? false;
  }

  Future<void> setNotifListenerEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyNotifListenerEnabled, value);
  }
}
