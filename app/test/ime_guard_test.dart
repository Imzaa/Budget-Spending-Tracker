import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:budget_tracking/services/android_ime_guard.dart';

TextEditingValue _val(String text, {int? offset}) {
  return TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: offset ?? text.length),
  );
}

void main() {
  group('AntiResurrectionInputFormatter', () {
    test('strips deleted word when IME resurrects it on next keystroke (video scenario)', () {
      var now = DateTime.utc(2026, 12, 4, 12, 0, 0);
      var restarts = 0;
      final guard = AntiResurrectionInputFormatter(
        onRestartInput: () => restarts++,
        clock: () => now,
        deleteDebounce: Duration.zero,
      );

      // Simulate typing "khakhairukakah" then backspacing char-by-char to empty.
      var cur = _val('khakhairukakah');
      while (cur.text.isNotEmpty) {
        final next = _val(cur.text.substring(0, cur.text.length - 1));
        cur = guard.formatEditUpdate(cur, next);
        now = now.add(const Duration(milliseconds: 20));
      }
      expect(cur.text, '');
      expect(restarts, greaterThanOrEqualTo(1));

      // Buggy IME flushes "khakhairukakah" + 'w' on the next keystroke.
      final restartsBeforeFlush = restarts;
      final res = guard.formatEditUpdate(cur, _val('khakhairukakahw'));
      expect(res.text, 'w');
      expect(res.selection.baseOffset, 1);
      expect(res.composing, TextRange.empty);
      expect(restarts, greaterThan(restartsBeforeFlush));
    });

    test('strips repeated ghost injection across consecutive keystrokes', () {
      var now = DateTime.utc(2026, 12, 4, 12, 0, 0);
      final guard = AntiResurrectionInputFormatter(
        onRestartInput: () {},
        clock: () => now,
        deleteDebounce: Duration.zero,
      );

      var cur = _val('khakhairukakah');
      while (cur.text.isNotEmpty) {
        cur = guard.formatEditUpdate(
          cur,
          _val(cur.text.substring(0, cur.text.length - 1)),
        );
      }

      cur = guard.formatEditUpdate(cur, _val('khakhairukakahw'));
      expect(cur.text, 'w');

      now = now.add(const Duration(milliseconds: 50));
      cur = guard.formatEditUpdate(cur, _val('khakhairukakahwi'));
      expect(cur.text, 'wi');

      now = now.add(const Duration(milliseconds: 50));
      cur = guard.formatEditUpdate(cur, _val('khakhairukakahwid'));
      expect(cur.text, 'wid');

      now = now.add(const Duration(milliseconds: 50));
      cur = guard.formatEditUpdate(cur, _val('khakhairukakahwidj'));
      expect(cur.text, 'widj');
      expect(cur.selection.baseOffset, 4);
    });

    test('strips resurrected suffix after partial deletion', () {
      final now = DateTime.utc(2026, 12, 4, 12, 0, 0);
      final guard = AntiResurrectionInputFormatter(
        onRestartInput: () {},
        clock: () => now,
        deleteDebounce: Duration.zero,
      );

      var cur = _val('khakhairukakah');
      while (cur.text.length > 'khakha'.length) {
        cur = guard.formatEditUpdate(
          cur,
          _val(cur.text.substring(0, cur.text.length - 1)),
        );
      }
      expect(cur.text, 'khakha');

      final res = guard.formatEditUpdate(cur, _val('khakhairukakahx'));
      expect(res.text, 'khakhax');
      expect(res.selection.baseOffset, 'khakhax'.length);
    });

    test('strips single-char ghost when paired with another keystroke', () {
      final guard = AntiResurrectionInputFormatter(
        onRestartInput: () {},
        deleteDebounce: Duration.zero,
      );

      final afterDelete = guard.formatEditUpdate(
        _val('khakhairukakah'),
        _val('khakhairukaka'),
      );
      expect(afterDelete.text, 'khakhairukaka');

      final res = guard.formatEditUpdate(afterDelete, _val('khakhairukakahw'));
      expect(res.text, 'khakhairukakaw');
    });

    test('allows intentionally retyping a single deleted character', () {
      final guard = AntiResurrectionInputFormatter(
        onRestartInput: () {},
        deleteDebounce: Duration.zero,
      );

      final afterDelete = guard.formatEditUpdate(
        _val('khakhairukakah'),
        _val('khakhairukaka'),
      );
      final retyped = guard.formatEditUpdate(
        afterDelete,
        _val('khakhairukakah'),
      );
      expect(retyped.text, 'khakhairukakah');
    });

    test('handles middle-of-email deletion and ghost resurrection', () {
      var now = DateTime.utc(2026, 12, 4, 12, 0, 0);
      final guard = AntiResurrectionInputFormatter(
        onRestartInput: () {},
        clock: () => now,
        deleteDebounce: Duration.zero,
      );

      // Delete "gmail" from "user@gmail.com" -> "user@.com"
      var cur = _val('user@gmail.com', offset: 10);
      for (final intermediate in [
        _val('user@gmai.com', offset: 9),
        _val('user@gma.com', offset: 8),
        _val('user@gm.com', offset: 7),
        _val('user@g.com', offset: 6),
        _val('user@.com', offset: 5),
      ]) {
        cur = guard.formatEditUpdate(cur, intermediate);
      }
      expect(cur.text, 'user@.com');

      // Buggy IME injects "gmail" before 'y'
      now = now.add(const Duration(milliseconds: 40));
      cur = guard.formatEditUpdate(cur, _val('user@gmaily.com', offset: 11));
      expect(cur.text, 'user@y.com');
      expect(cur.selection.baseOffset, 6);

      // Repeats ghost on 'a'
      now = now.add(const Duration(milliseconds: 40));
      cur = guard.formatEditUpdate(cur, _val('user@gmailya.com', offset: 12));
      expect(cur.text, 'user@ya.com');
      expect(cur.selection.baseOffset, 7);
    });

    test('allows clipboard paste of different text after deleting', () {
      final guard = AntiResurrectionInputFormatter(
        onRestartInput: () {},
        deleteDebounce: Duration.zero,
      );

      final afterDelete = guard.formatEditUpdate(_val('khakhairukakah'), _val(''));
      final pasted = guard.formatEditUpdate(afterDelete, _val('real@email.com'));
      expect(pasted.text, 'real@email.com');
    });

    test('rejects immediate exact ghost flush within 250ms', () {
      var now = DateTime.utc(2026, 12, 4, 12, 0, 0);
      final guard = AntiResurrectionInputFormatter(
        onRestartInput: () {},
        clock: () => now,
        deleteDebounce: Duration.zero,
      );

      final afterDelete = guard.formatEditUpdate(_val('khakhairukakah'), _val(''));
      now = now.add(const Duration(milliseconds: 50));
      final ghostFlush = guard.formatEditUpdate(afterDelete, _val('khakhairukakah'));
      expect(ghostFlush.text, '');
    });

    test('allows deliberate paste of same text after 500ms', () {
      var now = DateTime.utc(2026, 12, 4, 12, 0, 0);
      final guard = AntiResurrectionInputFormatter(
        onRestartInput: () {},
        clock: () => now,
        deleteDebounce: Duration.zero,
      );

      final afterDelete = guard.formatEditUpdate(_val('khakhairukakah'), _val(''));
      now = now.add(const Duration(milliseconds: 500));
      final pasted = guard.formatEditUpdate(afterDelete, _val('khakhairukakah'));
      expect(pasted.text, 'khakhairukakah');
    });

    test('leaves normal typing and select-all replacement untouched', () {
      final guard = AntiResurrectionInputFormatter(
        onRestartInput: () {},
        deleteDebounce: Duration.zero,
      );

      var cur = _val('');
      for (final ch in ['k', 'h', 'a']) {
        cur = guard.formatEditUpdate(cur, _val('${cur.text}$ch'));
      }
      expect(cur.text, 'kha');

      // Select all ("khakhairukakah") and replace directly with "w"
      final replaced = guard.formatEditUpdate(_val('khakhairukakah'), _val('w'));
      expect(replaced.text, 'w');
    });

    test('forController caches one guard per TextEditingController', () {
      final c1 = TextEditingController();
      final c2 = TextEditingController();
      addTearDown(() {
        c1.dispose();
        c2.dispose();
      });

      final g1a = AntiResurrectionInputFormatter.forController(c1);
      final g1b = AntiResurrectionInputFormatter.forController(c1);
      final g2 = AntiResurrectionInputFormatter.forController(c2);

      expect(identical(g1a, g1b), isTrue);
      expect(identical(g1a, g2), isFalse);
    });
  });
}
