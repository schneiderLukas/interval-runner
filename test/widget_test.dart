import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/main.dart';

void main() {
  testWidgets('App starts', (tester) async {
    await tester.pumpWidget(const IntervalRunnerApp());
    expect(find.textContaining('Interval Runner'), findsOneWidget);
  });
}
