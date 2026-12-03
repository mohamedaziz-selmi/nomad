import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'auth.dart';
import 'shell_host.dart';

/// Something the assistant may do or look up, on behalf of the signed-in
/// person. Contract addition (the handoff has no agent).
///
/// Modules opt in by listing tools in [NomadModule.assistantTools]; a module
/// that lists none is out of the assistant's reach entirely. Names are
/// snake_case and unique app-wide, prefixed by area (`care_…`, `journey_…`).
@immutable
class AssistantTool {
  const AssistantTool({
    required this.name,
    required this.description,
    required this.run,
    this.parameters = const {},
    this.required = const [],
    this.confirm,
  });

  final String name;

  /// What it does and when to use it, for the model (one or two sentences).
  final String description;

  /// JSON Schema `properties` of the arguments (`{"name": {"type": "string",
  /// "description": …}}`).
  final Map<String, Object?> parameters;
  final List<String> required;

  /// Non-null for anything that changes data: the question the person answers
  /// before it runs ("Add penicillin (severe) to your allergies?"). Read-only
  /// tools run without asking.
  final String Function(Map<String, Object?> args)? confirm;

  final Future<AssistantResult> Function(Map<String, Object?> args, AssistantContext context) run;

  /// The function declaration sent to the model (OpenAI-compatible shape).
  Map<String, Object?> toSchema() => {
    'type': 'function',
    'function': {
      'name': name,
      'description': description,
      'parameters': {'type': 'object', 'properties': parameters, 'required': required},
    },
  };
}

/// What a tool hands back: [summary] goes to the model (and to the offline
/// brain as the reply); [display] is shown to the person instead, if set.
@immutable
class AssistantResult {
  const AssistantResult(this.summary, {this.ok = true, this.display});

  const AssistantResult.failed(this.summary) : ok = false, display = null;

  final String summary;
  final bool ok;
  final String? display;
}

/// Where a tool runs: whose data, and a context for opening screens.
@immutable
class AssistantContext {
  const AssistantContext({required this.session, required this.buildContext, required this.now});

  /// Never null when a tool runs: the assistant needs someone signed in.
  final NomadSession session;
  final BuildContext buildContext;
  final DateTime now;
}

/// A hands-free wake word ("Hey Iroh"). Listens only while the app is in the
/// foreground and the person turned it on; the shell starts and stops it.
abstract interface class WakeWord {
  /// The person's switch (stored by the assistant's module).
  ValueListenable<bool> get enabled;

  /// Fires each time the phrase is heard.
  Stream<void> get heard;

  Future<void> start();
  Future<void> stop();
}

/// The assistant a module provides (Care's Uncle Iroh). The shell shows its
/// button on every screen except emergency and sign-in, and opens it.
@immutable
class AssistantEntry {
  const AssistantEntry({required this.name, required this.open, this.avatar, this.wakeWord, this.attention});

  /// "Uncle Iroh"
  final String name;

  /// Small round portrait for the button.
  final ImageProvider? avatar;

  /// Opens the assistant over [context]. [listen]: start listening at once
  /// (opened by voice or a long press).
  final void Function(BuildContext context, {bool listen}) open;
  final WakeWord? wakeWord;

  /// True when the assistant has something for the person right now (a trip
  /// tomorrow, a new country): the shell shows a dot on its button.
  final bool Function(ShellHost host)? attention;
}
