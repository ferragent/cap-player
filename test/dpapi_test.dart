import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage_windows/flutter_secure_storage_windows.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows DPAPI round-trip', () {
    final secret = Uint8List.fromList(utf8.encode('sk-test-മലയാളം-123'));
    final enc = Dpapi.protect(secret);
    expect(enc, isNot(equals(secret)));
    expect(utf8.decode(enc, allowMalformed: true).contains('sk-test'), isFalse);
    expect(Dpapi.unprotect(enc), secret);
  }, skip: !Platform.isWindows);
}
