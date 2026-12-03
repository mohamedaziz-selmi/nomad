/// NOMAD contracts and models shared by the shell and every module (handoff §9.1).
///
/// Modules depend on nomad_ui + nomad_core only. Never on each other, never on
/// nomad_shell.
library;

export 'src/contracts/app_links.dart';
export 'src/contracts/assistant.dart';
export 'src/contracts/auth.dart';
export 'src/contracts/carry.dart';
export 'src/contracts/dated_reminders.dart';
export 'src/contracts/emergency.dart';
export 'src/contracts/loyalty.dart';
export 'src/contracts/microphone.dart';
export 'src/contracts/nomad_module.dart';
export 'src/contracts/payments.dart';
export 'src/contracts/shell_host.dart';
export 'src/contracts/timeline.dart';
export 'src/contracts/trip_access.dart';
export 'src/demo.dart';
export 'src/journey/journey.dart';
export 'src/registry/module_registry.dart';
export 'src/storage/app_settings.dart';
export 'src/storage/carry_store.dart';
export 'src/storage/nomad_database.dart';
export 'src/storage/sync_engine.dart';
export 'src/storage/travel_data.dart';
