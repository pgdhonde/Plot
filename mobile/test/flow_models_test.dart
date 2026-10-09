import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/models/flow_models.dart';

FlowRunItem _run(int doneSteps, {bool authority = false}) => FlowRunItem(
      id: 'f',
      recordId: 'r',
      variant: 'sell',
      title: 'Sell',
      authority: authority,
      authorityNote: '',
      steps: [
        for (var i = 0; i < 6; i++)
          FlowStepState(
            index: i,
            status: i < doneSteps ? 'Completed' : 'Pending',
            date: null,
            outcome: '',
            person: '',
          ),
      ],
    );

void main() {
  test('next step is the first one not done', () {
    expect(_run(0).currentStep, 0);
    expect(_run(2).currentStep, 2);
    expect(_run(6).currentStep, isNull);
    expect(_run(6).finished, isTrue);
  });

  test('the authority checkpoint sits before step 3', () {
    final run = _run(2);
    expect(run.currentStep, flowAuthorityGateStep);
    expect(run.authority, isFalse);
  });
}
