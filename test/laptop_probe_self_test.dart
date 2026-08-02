import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/laptop.dart';

/// Proves the 1366x768 Hindi probe can actually FAIL.
///
/// A layout test that never fires is worse than no test: it converts "we did
/// not look" into "we checked and it was fine". These assert the machinery in
/// `support/laptop.dart` detects the two things it claims to — a horizontal
/// overflow and a vertical one — and that it reports the real surface size.
void main() {
  testWidgets('the viewport really is 1366x768 logical pixels',
      (tester) async {
    useLaptopViewport(tester);
    late Size size;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        size = MediaQuery.sizeOf(context);
        return const SizedBox();
      }),
    ));
    expect(size, kPilotLaptop,
        reason: 'DPR must be 1.0 so logical px == the laptop\'s real px');
  });

  testWidgets('a horizontal overflow IS caught', (tester) async {
    useLaptopViewport(tester);
    final errors = await captureLayoutErrors(() async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Row(children: [SizedBox(width: 2000, height: 10)]),
        ),
      ));
      await tester.pump();
    });

    expect(errors, isNotEmpty,
        reason: 'a 2000px row on a 1366px screen must be reported');
    expect(errors.first, contains('overflowed'));

    // And the assertion helper must turn that into a failure.
    expect(() => expectNoOverflow(errors, 'deliberate'), throwsA(anything));
  });

  testWidgets('a vertical overflow IS caught', (tester) async {
    useLaptopViewport(tester);
    final errors = await captureLayoutErrors(() async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Column(children: [SizedBox(height: 2000, width: 10)]),
        ),
      ));
      await tester.pump();
    });

    expect(errors, isNotEmpty);
    expect(() => expectNoOverflow(errors, 'deliberate'), throwsA(anything));
  });

  testWidgets('every overflow is collected, not just the first',
      (tester) async {
    useLaptopViewport(tester);
    final errors = await captureLayoutErrors(() async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Row(children: [SizedBox(width: 2000, height: 10)]),
              Row(children: [SizedBox(width: 3000, height: 10)]),
              Row(children: [SizedBox(width: 4000, height: 10)]),
            ],
          ),
        ),
      ));
      await tester.pump();
    });

    // This is the reason the helper exists: takeException() would surface one.
    expect(errors.length, greaterThanOrEqualTo(3),
        reason: 'a screen with three broken rows must report three');
  });

  testWidgets('a clean layout produces no errors', (tester) async {
    useLaptopViewport(tester);
    final errors = await captureLayoutErrors(() async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: Row(children: [SizedBox(width: 200, height: 10)])),
      ));
      await tester.pump();
    });

    expect(errors, isEmpty);
    expectNoOverflow(errors, 'clean'); // must not throw
  });
}
