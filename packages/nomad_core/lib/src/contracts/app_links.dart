import 'package:flutter/foundation.dart';

/// Requests from outside the widget tree (a tapped notification) to show a
/// tab, e.g. `AppLinks.tab.value = 'groups'`. The shell switches to it and
/// clears the request.
abstract final class AppLinks {
  static final ValueNotifier<String?> tab = ValueNotifier<String?>(null);
}
