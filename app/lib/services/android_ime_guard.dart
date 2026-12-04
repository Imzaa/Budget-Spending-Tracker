import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Platform bridge for resetting Android's InputMethodManager buffer after
/// text deletions so OEM / Gboard keyboards cannot resurrect deleted text.
class ImeService {
  ImeService._();

  static const MethodChannel _channel = MethodChannel('com.budgettracking/ime');

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> restartInput() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('restartInput');
    } catch (_) {}
  }

  /// Defers [restartInput] to a post-frame callback so Flutter's native
  /// EditableState is already synchronized before Android restarts the IME.
  static void scheduleRestartInput() {
    if (!_isAndroid) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => restartInput());
  }
}

/// Guards a text input against Android IME deleted-text resurrection bugs
/// (e.g. Gboard / OEM keyboards caching deleted words and re-injecting them
/// on the next keystroke) while preserving normal typing, cursor edits, and paste.
class AntiResurrectionInputFormatter extends TextInputFormatter {
  AntiResurrectionInputFormatter({
    VoidCallback? onRestartInput,
    DateTime Function()? clock,
    this.deleteDebounce = const Duration(milliseconds: 150),
  })  : _onRestartInput = onRestartInput ?? ImeService.scheduleRestartInput,
        _clock = clock ?? DateTime.now;

  static final Expando<AntiResurrectionInputFormatter> _byController =
      Expando<AntiResurrectionInputFormatter>('ime_anti_resurrection');

  /// Returns a persistent guard tied to [controller] so widget rebuilds never
  /// lose deletion history.
  static AntiResurrectionInputFormatter forController(
    TextEditingController controller,
  ) {
    return _byController[controller] ??= AntiResurrectionInputFormatter();
  }

  static const Duration _deleteMemoryWindow = Duration(seconds: 10);
  static const Duration _exactFlushWindow = Duration(milliseconds: 250);
  static const Duration _activeGhostWindow = Duration(milliseconds: 2500);

  final VoidCallback _onRestartInput;
  final DateTime Function() _clock;
  final Duration deleteDebounce;

  Timer? _debounceTimer;
  String? _preDeleteText;
  DateTime? _lastDeleteAt;

  String? _activeGhost;
  String _activeGhostPrefix = '';
  String _activeGhostSuffix = '';
  DateTime? _activeGhostAt;

  void _clearDeleteTracking() {
    _preDeleteText = null;
    _lastDeleteAt = null;
  }

  void _clearActiveGhost() {
    _activeGhost = null;
    _activeGhostPrefix = '';
    _activeGhostSuffix = '';
    _activeGhostAt = null;
  }

  void _clearAll() {
    _clearDeleteTracking();
    _clearActiveGhost();
  }

  void _scheduleDebouncedRestart() {
    if (deleteDebounce <= Duration.zero) {
      _onRestartInput();
      return;
    }
    _debounceTimer = Timer(deleteDebounce, _onRestartInput);
  }

  static int _commonPrefixLength(String a, String b) {
    final maxLen = math.min(a.length, b.length);
    var i = 0;
    while (i < maxLen && a.codeUnitAt(i) == b.codeUnitAt(i)) {
      i++;
    }
    return i;
  }

  static int _commonSuffixLength(String a, String b, int prefixLen) {
    final maxSuffix = math.min(a.length, b.length) - prefixLen;
    var s = 0;
    while (s < maxSuffix &&
        a.codeUnitAt(a.length - 1 - s) == b.codeUnitAt(b.length - 1 - s)) {
      s++;
    }
    return s;
  }

  static bool _isContiguousDeletion(String oldText, String newText) {
    if (newText.length >= oldText.length) return false;
    final prefixLen = _commonPrefixLength(oldText, newText);
    final suffixLen = _commonSuffixLength(oldText, newText, prefixLen);
    return prefixLen + suffixLen == newText.length;
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final oldText = oldValue.text;
    final newText = newValue.text;
    if (oldText == newText) {
      return newValue;
    }

    _debounceTimer?.cancel();
    _debounceTimer = null;

    final now = _clock();
    if (_lastDeleteAt != null &&
        now.difference(_lastDeleteAt!) > _deleteMemoryWindow) {
      _clearDeleteTracking();
    }
    if (_activeGhost != null &&
        (_activeGhostAt == null ||
            now.difference(_activeGhostAt!) > _activeGhostWindow)) {
      _clearActiveGhost();
    }

    // 1. Check active ghost repetition first (broken IME repeating deleted word
    //    across multiple consecutive keystrokes before restartInput settles).
    final activeGhost = _activeGhost;
    if (activeGhost != null && newText.length > oldText.length) {
      final prefix = _activeGhostPrefix;
      final suffix = _activeGhostSuffix;
      if (oldText.length >= prefix.length + suffix.length &&
          oldText.startsWith(prefix) &&
          oldText.endsWith(suffix) &&
          newText.startsWith(prefix) &&
          newText.endsWith(suffix)) {
        final oldMiddle =
            oldText.substring(prefix.length, oldText.length - suffix.length);
        final prefixWithGhost = '$prefix$activeGhost$oldMiddle';
        if (newText.length >= prefixWithGhost.length + suffix.length &&
            newText.startsWith(prefixWithGhost)) {
          final extraTyped = newText.substring(
            prefixWithGhost.length,
            newText.length - suffix.length,
          );
          if (extraTyped.isNotEmpty) {
            final cleaned = '$prefix$oldMiddle$extraTyped$suffix';
            final cursor = prefix.length + oldMiddle.length + extraTyped.length;
            _activeGhostAt = now;
            _clearDeleteTracking();
            _onRestartInput();
            return TextEditingValue(
              text: cleaned,
              selection: TextSelection.collapsed(offset: cursor),
              composing: TextRange.empty,
            );
          } else if (_activeGhostAt != null &&
              now.difference(_activeGhostAt!) < _exactFlushWindow) {
            _activeGhostAt = now;
            _onRestartInput();
            return oldValue.copyWith(composing: TextRange.empty);
          }
        }
      }
    }

    // 2. Track contiguous deletions (char-by-char backspace or select+delete).
    if (_isContiguousDeletion(oldText, newText)) {
      _clearActiveGhost();
      _preDeleteText ??= oldText;
      _lastDeleteAt = now;
      if (newText.isEmpty) {
        _onRestartInput();
      } else {
        _scheduleDebouncedRestart();
      }
      return newValue;
    }

    // 3. Detect deleted-chunk resurrection on subsequent text insertion.
    final preDeleteText = _preDeleteText;
    final lastDeleteAt = _lastDeleteAt;
    if (preDeleteText != null &&
        lastDeleteAt != null &&
        preDeleteText.length > oldText.length &&
        newText.length > oldText.length) {
      final prefixLen = _commonPrefixLength(preDeleteText, oldText);
      final suffixLen = _commonSuffixLength(preDeleteText, oldText, prefixLen);
      if (prefixLen + suffixLen == oldText.length) {
        final prefix = oldText.substring(0, prefixLen);
        final suffix = oldText.substring(oldText.length - suffixLen);
        final deleted = preDeleteText.substring(
          prefixLen,
          preDeleteText.length - suffixLen,
        );

        if (deleted.isNotEmpty &&
            newText.length >= prefix.length + suffix.length &&
            newText.startsWith(prefix) &&
            newText.endsWith(suffix)) {
          final inserted = newText.substring(
            prefix.length,
            newText.length - suffix.length,
          );

          if (inserted.startsWith(deleted)) {
            final typed = inserted.substring(deleted.length);
            if (typed.isNotEmpty && (deleted.length >= 2 || typed.length == 1)) {
              final cleaned = '$prefix$typed$suffix';
              final cursor = prefix.length + typed.length;
              _activeGhost = deleted;
              _activeGhostPrefix = prefix;
              _activeGhostSuffix = suffix;
              _activeGhostAt = now;
              _clearDeleteTracking();
              _onRestartInput();
              return TextEditingValue(
                text: cleaned,
                selection: TextSelection.collapsed(offset: cursor),
                composing: TextRange.empty,
              );
            }
            if (typed.isEmpty &&
                deleted.length >= 2 &&
                now.difference(lastDeleteAt) < _exactFlushWindow) {
              _activeGhost = deleted;
              _activeGhostPrefix = prefix;
              _activeGhostSuffix = suffix;
              _activeGhostAt = now;
              _clearDeleteTracking();
              _onRestartInput();
              return oldValue.copyWith(composing: TextRange.empty);
            }
          }
        }
      }
    }

    // Normal edit / paste / select-all replacement — reset guard state.
    _clearAll();
    return newValue;
  }
}
