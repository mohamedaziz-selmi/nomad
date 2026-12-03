import 'package:flutter/foundation.dart';

/// A group whose chat should open (from a tapped push notification). The
/// Groups screen opens it as soon as it is shown, then clears it.
abstract final class GroupLinks {
  static final ValueNotifier<String?> openChat = ValueNotifier<String?>(null);
}
