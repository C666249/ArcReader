import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wenku8_flutter/arc_reader_brightness_gauge.dart';

void main() {
  test('slow brightness steps cause visible inertial overshoot and damping', () {
    final wave = ArcLiquidSurfaceMotion();
    final samples = <double>[];
    // A finger creeps through only two percentage points; each event is
    // 0.2% and would previously make an almost invisible liquid wobble.
    for (var frame = 0; frame < 180; frame++) {
      if (frame < 10) wave.onTargetDelta(.002);
      wave.advance(1 / 120);
      wave.advance(1 / 120);
      samples.add(wave.displacement);
    }
    final peak = samples.reduce((a, b) => a > b ? a : b);
    final valley = samples.reduce((a, b) => a < b ? a : b);
    expect(peak, greaterThan(4.0)); // clearly visible on 98dp meter
    expect(valley, lessThan(-.8)); // crosses equilibrium, no flat easing
    expect(wave.isSettled, isTrue); // no perpetual frame ticker
    expect(wave.displacement, 0);
  });

  test('slosh changes direction on dimming and settles at zero', () {
    final wave = ArcLiquidSurfaceMotion();
    wave.onTargetDelta(-.01);
    final samples = <double>[];
    for (var frame = 0; frame < 160; frame++) {
      wave.advance(1 / 120);
      wave.advance(1 / 120);
      samples.add(wave.displacement);
    }
    expect(samples.reduce((a, b) => a < b ? a : b), lessThan(-3));
    expect(samples.reduce((a, b) => a > b ? a : b), greaterThan(.7));
    expect(wave.isSettled, isTrue);
  });

  test('surface waves stay bounded and reset without residual motion', () {
    final wave = ArcLiquidSurfaceMotion();
    for (var frame = 0; frame < 65; frame++) {
      wave.onTargetDelta(.04);
      wave.advance(1 / 120);
      wave.advance(1 / 120);
      expect(wave.displacement.abs(),
          lessThanOrEqualTo(ArcLiquidSurfaceMotion.maxDisplacement));
    }
    wave.reset();
    expect(wave.displacement, 0);
    expect(wave.speed, 0);
    expect(wave.isSettled, isTrue);
  });

  testWidgets('slosh meter tracks changes and hides after release',
      (tester) async {
    final level = ValueNotifier<double?>(null);
    addTearDown(level.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(child: ArcSloshBrightnessGauge(level: level)),
      ),
    ));
    expect(find.byKey(const ValueKey('arc-liquid-brightness-gauge')),
        findsNothing);
    level.value = .24;
    await tester.pump();
    expect(find.text('24%'), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    level.value = .86;
    await tester.pump();
    expect(find.text('86%'), findsNothing);
    expect(find.byKey(const ValueKey('arc-liquid-brightness-fluid')),
        findsOneWidget);
    level.value = null;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('arc-liquid-brightness-gauge')),
        findsNothing);
  });

  testWidgets('single right-edge glass is 8x98 and fades in smoothly',
      (tester) async {
    final level = ValueNotifier<double?>(null);
    addTearDown(level.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(child: ArcSloshBrightnessGauge(level: level)),
      ),
    ));
    level.value = .65;
    await tester.pump();
    final gauge = find.byKey(
      const ValueKey('arc-liquid-brightness-gauge'),
    );
    final fluid = find.byKey(
      const ValueKey('arc-liquid-brightness-fluid'),
    );
    expect(gauge, findsOneWidget);
    expect(ArcSloshBrightnessGauge.entranceDuration,
        const Duration(milliseconds: 90));
    expect(ArcSloshBrightnessGauge.releaseHold,
        const Duration(milliseconds: 1500));
    expect(ArcSloshBrightnessGauge.exitDuration,
        const Duration(milliseconds: 260));
    expect(tester.getSize(fluid), const Size(8, 98));
    expect(tester.getSize(gauge), const Size(8, 98));
    expect(find.text('65%'), findsNothing);
    expect(find.byKey(const ValueKey('arc-liquid-brightness-percent')),
        findsNothing);

    // The fade is running in the first animation frame, rather than
    // jumping from absent directly to a fully visible card.
    final fadeFinder = find.byKey(
      const ValueKey('arc-liquid-brightness-fade'),
    );
    expect(fadeFinder, findsOneWidget);
    final initial = tester.widget<FadeTransition>(fadeFinder);
    expect(initial.opacity.value, closeTo(0, .01));
    // First actual rendered drag frame must already be visible.
    await tester.pump(const Duration(milliseconds: 16));
    final firstFrame = tester.widget<FadeTransition>(fadeFinder);
    expect(firstFrame.opacity.value, greaterThan(.1));
    expect(firstFrame.opacity.value, lessThan(1));

    // Still a true fade rather than a one-frame pop.
    await tester.pump(const Duration(milliseconds: 32));
    final partial = tester.widget<FadeTransition>(fadeFinder);
    expect(partial.opacity.value, greaterThan(.5));
    expect(partial.opacity.value, lessThan(.99));

    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<FadeTransition>(fadeFinder).opacity.value,
        closeTo(1, .01));
    level.value = null;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 340));
    expect(gauge, findsNothing);
  });

  testWidgets('dark theme retains the same single glass-only geometry',
      (tester) async {
    final level = ValueNotifier<double?>(.42);
    addTearDown(level.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: Scaffold(
        body: Center(child: ArcSloshBrightnessGauge(level: level)),
      ),
    ));
    expect(find.text('42%'), findsNothing);
    expect(tester.getSize(
      find.byKey(const ValueKey('arc-liquid-brightness-fluid')),
    ), const Size(8, 98));
  });

  testWidgets('HUD enters from right and remains fixed, not finger-following',
      (tester) async {
    final level = ValueNotifier<double?>(null);
    addTearDown(level.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 9),
                  child: ArcSloshBrightnessGauge(level: level),
                ),
              ),
            ),
          ],
        ),
      ),
    ));
    level.value = .5;
    await tester.pump();
    final slide = find.byKey(
      const ValueKey('arc-brightness-slide-from-right'),
    );
    final start = tester.widget<Transform>(slide);
    // 12dp initial rightward slide; the old test expected the prior 18dp.
    expect(start.transform.storage[12], closeTo(12, .001));
    await tester.pump(const Duration(milliseconds: 160));
    final ended = tester.widget<Transform>(slide);
    expect(ended.transform.storage[12], closeTo(0, .001));
    final hud = find.byKey(const ValueKey('arc-liquid-brightness-gauge'));
    final center = tester.getCenter(hud);
    final screen = tester.getSize(find.byType(Scaffold));
    // The static right-center position is independent of input pointer Y.
    expect(center.dy, closeTo(screen.height / 2, 1));
    expect(screen.width - center.dx, closeTo(13, 1));
  });

  testWidgets('first max/min boundary triggers a temporary elastic lengthening',
      (tester) async {
    final level = ValueNotifier<double?>(.7);
    final limit = ValueNotifier<double?>(null);
    addTearDown(level.dispose);
    addTearDown(limit.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ArcSloshBrightnessGauge(
            level: level,
            limitReached: limit,
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 180));
    final pulse = find.byKey(
      const ValueKey('arc-brightness-limit-stretch'),
    );
    expect(pulse, findsOneWidget);
    limit.value = 1;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    final upper = tester.widget<Transform>(pulse);
    expect(upper.alignment, Alignment.bottomCenter);
    expect(upper.transform.storage[5], greaterThan(1.04));
    expect(upper.transform.storage[5], lessThan(1.20));
    // Complete the forward animation and give the reverse animation a
    // separate frame to start; one long pump would only START its reverse.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 240));
    expect(tester.widget<Transform>(pulse).transform.storage[5],
        closeTo(1, .002));

    limit.value = null;
    limit.value = 0;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    final lower = tester.widget<Transform>(pulse);
    expect(lower.alignment, Alignment.topCenter);
    expect(lower.transform.storage[5], greaterThan(1.04));
    // Complete the forward animation and give the reverse animation a
    // separate frame to start; one long pump would only START its reverse.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 240));
    expect(tester.widget<Transform>(pulse).transform.storage[5],
        closeTo(1, .002));
  });

  testWidgets('reduced motion disables stretch but retains the visible HUD',
      (tester) async {
    final level = ValueNotifier<double?>(.8);
    final limit = ValueNotifier<double?>(null);
    addTearDown(level.dispose);
    addTearDown(limit.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ArcSloshBrightnessGauge(
            level: level,
            limitReached: limit,
            reduceMotion: true,
          ),
        ),
      ),
    ));
    limit.value = 1;
    await tester.pump();
    final pulse = tester.widget<Transform>(find.byKey(
      const ValueKey('arc-brightness-limit-stretch'),
    ));
    expect(pulse.transform.storage[5], closeTo(1, .001));
    expect(tester.getSize(find.byKey(
      const ValueKey('arc-liquid-brightness-fluid'),
    )), const Size(8, 98));
  });

  testWidgets('reduced motion still shows accurate brightness',
      (tester) async {
    final level = ValueNotifier<double?>(.375);
    addTearDown(level.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ArcSloshBrightnessGauge(level: level, reduceMotion: true),
        ),
      ),
    ));
    expect(find.byKey(const ValueKey('arc-liquid-brightness-gauge')),
        findsOneWidget);
    expect(find.text('38%'), findsNothing);
    level.value = 1;
    await tester.pump();
    expect(find.byKey(const ValueKey('arc-liquid-brightness-gauge')),
        findsOneWidget);
    expect(find.text('100%'), findsNothing);
  });
}
