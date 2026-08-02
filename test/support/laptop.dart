import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// The pilot's actual laptop: a cheap 1366x768 Windows machine, the most common
/// resolution in the shops this ships to. Tests that render at a generous
/// surface (1800x2800 and friends) prove only that a layout *can* fit somewhere,
/// which is not the question a shopkeeper asks.
const Size kPilotLaptop = Size(1366, 768);

/// Pin the test surface to [kPilotLaptop] at DPR 1.0, so logical pixels equal
/// the laptop's real pixels and nothing is quietly scaled into fitting.
void useLaptopViewport(WidgetTester tester, {Size size = kPilotLaptop}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Every layout error raised while [body] ran.
///
/// `tester.takeException()` surfaces only the *first* pending exception, so a
/// screen with six overflowing rows reports one and hides five. This installs a
/// collector for the duration instead, which is what makes the failure list in
/// STATUS §1.12 complete rather than one-at-a-time.
Future<List<String>> captureLayoutErrors(
  Future<void> Function() body,
) async {
  final errors = <String>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (details) => errors.add(details.exceptionAsString());
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  return errors;
}

/// True for the RenderFlex/RenderBox messages that mean "this did not fit".
bool _isOverflow(String e) =>
    e.contains('overflowed') || e.contains('A RenderFlex overflowed');

/// Every string currently being **truncated** — ellipsized or clipped past its
/// last allowed line.
///
/// This is the Hindi failure mode that raises no exception at all. A `Text`
/// with `overflow: TextOverflow.ellipsis` inside a fixed-width cell does not
/// throw when the content no longer fits; it silently becomes "आपूर्तिकर्ता…".
/// English fits, Devanagari does not, and nothing in the test output says so.
/// Overflow errors alone would score such a screen as clean.
List<String> truncatedText(WidgetTester tester) {
  final out = <String>[];
  for (final p in tester.allRenderObjects.whereType<RenderParagraph>()) {
    if (p.didExceedMaxLines) {
      final t = p.text.toPlainText().trim();
      if (t.isNotEmpty) out.add(t);
    }
  }
  return out;
}

/// Assert no *label* is being truncated on [screen].
///
/// [allowed] lists strings that may legitimately ellipsize — free-text the shop
/// typed (a long product or supplier name), where truncation is a display
/// choice rather than a layout defect. Anything else being cut off means the
/// Hindi string does not fit the space the design gave it.
void expectNoTruncatedLabels(
  WidgetTester tester,
  String screen, {
  List<String> allowed = const [],
}) {
  final cut = truncatedText(tester)
      .where((t) => !allowed.any((a) => t.contains(a)))
      .toSet()
      .toList();
  expect(
    cut,
    isEmpty,
    reason: '$screen truncates these in Hindi at '
        '${kPilotLaptop.width.toInt()}x${kPilotLaptop.height.toInt()}:\n'
        '${cut.map((e) => '  • "$e"').join('\n')}',
  );
}

/// Assert [screen] laid out at 1366x768 with nothing clipped or overflowing.
///
/// Reports **all** offending messages, and reports non-layout exceptions
/// separately so a screen that threw is never mistaken for one that fitted.
void expectNoOverflow(List<String> errors, String screen) {
  final overflow = errors.where(_isOverflow).toList();
  final other = errors.where((e) => !_isOverflow(e)).toList();

  expect(
    overflow,
    isEmpty,
    reason: '$screen overflows at ${kPilotLaptop.width.toInt()}x'
        '${kPilotLaptop.height.toInt()} in Hindi:\n${overflow.join('\n\n')}',
  );
  expect(
    other,
    isEmpty,
    reason: '$screen raised a non-layout error:\n${other.join('\n\n')}',
  );
}
