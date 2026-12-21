import 'package:flutter/foundation.dart';

/// Tapping the reminder to lock a pay period (Phase 25) opens that period.
/// Like the chat's, it can arrive before anyone is logged in, so it is kept
/// until the Dashboard opens it.
class PayPeriodOpener {
  PayPeriodOpener._();

  /// Goes up by one each time a reminder is tapped.
  static final taps = ValueNotifier<int>(0);

  static String? _pending;

  static void open(String periodKey) {
    _pending = periodKey;
    taps.value++;
  }

  /// The period waiting to be opened, if any; clears it.
  static String? take() {
    final key = _pending;
    _pending = null;
    return key;
  }
}
