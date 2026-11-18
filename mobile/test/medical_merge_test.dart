import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/state/app_state.dart';

Record _rec(String id, String category) => Record(
    id: id,
    familyId: 'f1',
    category: category,
    subtype: '',
    title: id,
    ownerUserId: 'u1',
    fields: const []);

void main() {
  test('Medical history records show inside Medical records',
      skip: !medicalMergeEnabled, () {
    final state = AppState(
      api: ApiClient(baseUrl: 'http://test'),
      crypto: CryptoService(),
      store: SecureStore(),
    )..records = [_rec('h1', 'health'), _rec('m1', 'history')];
    expect(shownCategory('history'), 'health');
    expect([for (final r in state.recordsForCategory('health')) r.id],
        ['h1', 'm1']);
    // Not counted twice.
    expect(state.recordsForCategory('history'), isEmpty);
    expect(hiddenCategoryIds, contains('history'));
  });

  test('Bank deposits is hidden', () {
    expect(hiddenCategoryIds.contains('savings'), !savingsCategoryEnabled);
  });
}
