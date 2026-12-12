import 'package:flutter/foundation.dart';

/// Tapping a chat notification (Phase 21) opens the machinery chat. The
/// notification can arrive before anyone is logged in (the app was closed),
/// so it is kept as [pending] until the chat button on the home screen
/// opens the chat.
class ChatOpener {
  ChatOpener._();

  /// Goes up by one each time a chat notification is tapped.
  static final taps = ValueNotifier<int>(0);

  /// A tap the chat button hasn't acted on yet.
  static bool pending = false;

  static void open() {
    pending = true;
    taps.value++;
  }

  /// Whether a tap was waiting; clears it.
  static bool take() {
    final was = pending;
    pending = false;
    return was;
  }
}
