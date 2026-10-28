// ADR-006: backup codes — format, typing tolerance, and the exact
// construction the server tests use (test vector from
// backend/tests/test_recovery_codes.py's construction).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/crypto_service.dart';

void main() {
  final crypto = CryptoService();

  test(
      'codes are 20 Crockford characters in groups of 4, never with an '
      'ambiguous letter', () {
    final seen = <String>{};
    for (var i = 0; i < 500; i++) {
      final code = crypto.generateBackupCode();
      expect(
          code,
          matches(
              RegExp(r'^([0-9A-HJKMNP-TV-Z]{4}-){4}[0-9A-HJKMNP-TV-Z]{4}$')));
      seen.add(code);
    }
    expect(seen.length, 500, reason: 'codes repeat — randomness is broken');
  });

  test('codes are read back however they are typed', () {
    const code = 'K7QF-2M9D-XR4T-8BH1-3NPA';
    for (final typed in [
      code,
      code.toLowerCase(),
      code.replaceAll('-', ''),
      code.replaceAll('-', ' '),
      ' k7qf 2m9d-xr4t 8bhl 3npa ', // l for 1
      'K7QF-2M9D-XR4T-8BHI-3NPA', // I for 1
    ]) {
      expect(CryptoService.normalizeBackupCode(typed), 'K7QF2M9DXR4T8BH13NPA',
          reason: typed);
    }
    expect(CryptoService.normalizeBackupCode('K7QF-2M9D'), isNull);
    expect(
        CryptoService.normalizeBackupCode('K7QF-2M9D-XR4T-8BHW-3NP!'), isNull);
    expect(
        CryptoService.normalizeBackupCode('U7QF-2M9D-XR4T-8BHW-3NPA'), isNull,
        reason: 'U is not in the alphabet');
  });

  test('round trip: every generated code unlocks its own copy, and only it',
      () async {
    final rootKey = crypto.randomBytes(32);
    for (var i = 0; i < 20; i++) {
      final code = crypto.generateBackupCode();
      final copy = await crypto.lockRootKeyWithBackupCode(
          code: code, userId: 'u1', rootKey: rootKey);
      final opened = await crypto.unlockRootKeyWithBackupCode(
        code: code.toLowerCase().replaceAll('-', ' '),
        userId: 'u1',
        ciphertext: copy.ciphertext,
        nonce: copy.nonce,
      );
      expect(opened, rootKey);
      // Another code, or the same code for another user, fails.
      await expectLater(
        crypto.unlockRootKeyWithBackupCode(
            code: crypto.generateBackupCode(),
            userId: 'u1',
            ciphertext: copy.ciphertext,
            nonce: copy.nonce),
        throwsA(anything),
      );
      await expectLater(
        crypto.unlockRootKeyWithBackupCode(
            code: code,
            userId: 'u2',
            ciphertext: copy.ciphertext,
            nonce: copy.nonce),
        throwsA(anything),
      );
    }
  });

  test('matches the server-side construction (test vector)', () async {
    const code = 'K7QF-2M9D-XR4T-8BHW-3NPA';
    const user = 'u-123';
    expect(await crypto.backupCodeLookupId(code, user),
        '21c9088625fc6ceeee92d175ec8be3a2');
    final opened = await crypto.unlockRootKeyWithBackupCode(
      code: code,
      userId: user,
      ciphertext:
          '+bXVgjoXBSSarU4qNguTUrHekODPdzff/Q4ZtDB1jwXP+6mdXOSqDfd4YhXLo142',
      nonce: base64Encode(List<int>.generate(12, (i) => 100 + i)),
    );
    expect(opened, List<int>.generate(32, (i) => i));
  });
}
