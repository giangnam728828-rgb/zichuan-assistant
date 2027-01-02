// Diagnostic negative control, never a product test. Exercise the actual
// flutter_test timeout path, not a timer that throws its own TimeoutException.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('PR5 framework timeout control', (tester) async {
    await Completer<void>().future;
  }, timeout: const Timeout(Duration(seconds: 3)));
}
