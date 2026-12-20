import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_next/features/orders/ui/engine_widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('плюс прибавляет шаг, но не выше максимума', (tester) async {
    final controller = TextEditingController(text: '1');
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      CupertinoApp(
        home: Center(
          child: EngineQtyControl(
            controller: controller,
            step: 500,
            max: () => 2000,
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(CupertinoIcons.add));
    await tester.pump();
    expect(controller.text, '1,5');

    await tester.tap(find.byIcon(CupertinoIcons.add));
    await tester.pump();
    expect(controller.text, '2');

    // Максимум достигнут: кнопка неактивна.
    await tester.tap(find.byIcon(CupertinoIcons.add));
    await tester.pump();
    expect(controller.text, '2');
  });

  testWidgets('минус уменьшает и очищает поле на нуле', (tester) async {
    final controller = TextEditingController(text: '1');
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      CupertinoApp(
        home: Center(
          child: EngineQtyControl(
            controller: controller,
            step: 1000,
            max: () => 5000,
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(CupertinoIcons.minus));
    await tester.pump();
    expect(controller.text, '');
  });
}
