/// NOMAD shared shell: router, NomadShell (bar, Kit tag, Kit sheet), Journey
/// home, SOS key and the Emergency screen. Owned by the shell lead.
library;

export 'src/app/nomad_app.dart' show NomadApp, buildNomadRouter;
export 'src/auth/auth_screens.dart' show AuthRoutes;
export 'src/auth/placeholder_auth.dart';
export 'src/emergency/emergency_screen.dart' show EmergencyScreen;
export 'src/services/device_bridge.dart';
export 'src/services/emergency_numbers.dart';
export 'src/services/location_reader.dart';
export 'src/services/shell_services.dart' show ShellServices;
export 'src/sos/emergency_controller.dart' show EmergencyController;
