import 'package:creator_agent/ui/smooth_scroll.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late SmoothScrollController sc;
  Future<void> pump(WidgetTester t) async {
    sc = SmoothScrollController();
    addTearDown(sc.dispose);
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: ListView(controller: sc, children: const [SizedBox(height: 5000)]),
    ));
  }

  Future<void> wheel(WidgetTester t, double dy) => t.sendEventToBinding(
    PointerScrollEvent(position: const Offset(100, 100), scrollDelta: Offset(0, dy)),
  );

  testWidgets('A wheel notch glides and quick notches add up', (t) async {
    await pump(t);
    await wheel(t, 100);
    await t.pump();
    await t.pump(const Duration(milliseconds: 32));
    expect(sc.offset, inExclusiveRange(0, 100));
    await wheel(t, 100);
    await t.pumpAndSettle();
    expect(sc.offset, 200);
  });

  testWidgets('Reversing the wheel starts from where the page is', (t) async {
    await pump(t);
    sc.jumpTo(1000);
    await wheel(t, 100);
    await t.pump();
    await t.pump(const Duration(milliseconds: 32));
    final at = sc.offset;
    await wheel(t, -100);
    await t.pumpAndSettle();
    expect(sc.offset, closeTo(at - 100, .01));
  });

  testWidgets('Small touchpad steps stay direct and edges hold', (t) async {
    await pump(t);
    await wheel(t, 8);
    expect(sc.offset, 8);
    await wheel(t, -100);
    await t.pumpAndSettle();
    expect(sc.offset, 0);
  });
}
