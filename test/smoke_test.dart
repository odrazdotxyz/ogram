import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/app.dart';
import 'package:ogram/services.dart';

void main() {
  testWidgets('the app starts on Photos', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(OgramApp(services: Services.fake()));
    final photos = find.bySemanticsLabel(RegExp('^Photos'));
    expect(photos, findsOneWidget);
    expect(tester.getSemantics(photos), containsSemantics(isSelected: true));
    semantics.dispose();
  });
}
