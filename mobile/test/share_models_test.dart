import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/models/share_models.dart';

void main() {
  test('initials from email addresses', () {
    expect(emailInitials('asha.kulkarni@example.com'), 'AK');
    expect(emailInitials('pournimagr02@gmail.com'), 'PO');
    expect(emailInitials('raj_mehta99@x.in'), 'RM');
    expect(emailInitials('a@x.com'), 'A');
    expect(emailInitials('42@x.com'), '4');
  });
}
