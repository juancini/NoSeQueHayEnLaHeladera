import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/core/widgets/cafe_button.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    VoidCallback? onPressed,
    bool? selected,
  }) =>
      tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 160,
              child: CafeButton(
                icon: Icons.add,
                label: 'Agregar',
                selected: selected,
                onPressed: onPressed,
              ),
            ),
          ),
        ),
      );

  double labelTop(WidgetTester tester) =>
      tester.getTopLeft(find.text('Agregar')).dy;

  testWidgets('sinks while it is held and comes back up', (tester) async {
    var presses = 0;
    await pump(tester, onPressed: () => presses++);
    final up = labelTop(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(CafeButton)),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(labelTop(tester), greaterThan(up + 3));
    expect(presses, 0);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(labelTop(tester), up);
    expect(presses, 1);
  });

  testWidgets('stays down while it is the chosen one', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, onPressed: () {}, selected: false);
    final up = labelTop(tester);
    await pump(tester, onPressed: () {}, selected: true);
    await tester.pumpAndSettle();

    expect(labelTop(tester), greaterThan(up + 3));
    expect(
      tester.getSemantics(find.text('Agregar')),
      matchesSemantics(
        label: 'Agregar',
        isButton: true,
        isSelected: true,
        hasSelectedState: true,
        isEnabled: true,
        hasEnabledState: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('does nothing while it is disabled', (tester) async {
    await pump(tester);
    final up = labelTop(tester);
    await tester.press(find.byType(CafeButton));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(labelTop(tester), up);
  });
}
