import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/bank_badges.dart';

String? short(Map<String, String>? values) => bankBadgeFor(values)?.short;

double _luminance(Color c) => c.computeLuminance();

double _contrast(Color a, Color b) {
  final x = _luminance(a), y = _luminance(b);
  return (([x, y]..sort()).last + 0.05) / (([x, y]..sort()).first + 0.05);
}

void main() {
  test('the IFSC code names the bank, whatever the name says', () {
    expect(short({'IFSC': 'SBIN0001234'}), 'SBI');
    expect(short({'IFSC': ' hdfc0000060 '}), 'HDFC');
    expect(short({'IFSC': 'UTIB0000123', 'Bank name': 'my salary bank'}),
        'AXIS');
    expect(bankBadgeFor({'IFSC': 'KKBK0000958'})!.name, 'Kotak Mahindra Bank');
  });

  test('without a usable IFSC, the bank name is matched', () {
    expect(short({'Bank name': 'State Bank of India'}), 'SBI');
    expect(short({'Bank name': 'SBI'}), 'SBI');
    expect(short({'Bank name': 'The HDFC Bank Ltd.'}), 'HDFC');
    expect(short({'Bank name': 'ICICI Bank, Andheri'}), 'ICICI');
    expect(short({'Bank name': 'kotak', 'IFSC': 'not a code'}), 'KMB');
    expect(short({'Bank name': 'IDFC FIRST Bank Limited'}), 'IDFC');
  });

  test('similar names go to the right bank', () {
    expect(short({'Bank name': 'Indian Overseas Bank'}), 'IOB');
    expect(short({'Bank name': 'Indian Bank'}), 'IB');
    expect(short({'Bank name': 'Bank of India'}), 'BOI');
    expect(short({'Bank name': 'Central Bank of India'}), 'CBI');
    expect(short({'Bank name': 'Union Bank of India'}), 'UBI');
    expect(short({'Bank name': 'Bank of Maharashtra'}), 'BOM');
    // Not the same bank just because a word matches.
    expect(short({'Bank name': 'Baroda Gujarat Gramin Bank'}), 'BGG');
  });

  test('an unknown bank gets its initials on Tijori colours', () {
    final b = bankBadgeFor({'Bank name': 'Janata Sahakari Bank'})!;
    expect(b.short, 'JS');
    expect(b.name, isEmpty);
    expect(short({'Bank name': 'Saraswat Co-operative Bank Ltd'}), 'S');
    expect(short({'Bank name': 'Bank'}), 'B');
  });

  test('nothing to go on: no badge (the usual icon is shown)', () {
    expect(bankBadgeFor(null), isNull);
    expect(bankBadgeFor({}), isNull);
    expect(bankBadgeFor({'Bank name': '  ', 'IFSC': ''}), isNull);
    expect(bankBadgeFor({'IFSC': 'ZZZZ0000001'}), isNull);
  });

  test('white text is readable on every bank colour', () {
    for (final c in knownBankColors) {
      expect(_contrast(c, Colors.white), greaterThanOrEqualTo(4.5),
          reason: 'colour $c');
    }
  });

  testWidgets('the badge shows the short name and reads as the bank',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Center(
          child: BankBadge(bankBadgeFor({'IFSC': 'ICIC0000001'})!)),
    ));
    expect(find.text('ICICI'), findsOneWidget);
    expect(find.bySemanticsLabel('ICICI Bank'), findsOneWidget);
  });
}
