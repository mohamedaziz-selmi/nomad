/// Mock data switch for prototypes and manual QA:
/// `flutter run --dart-define=NOMAD_DEMO=true`.
///
/// Off by default, so release builds never show invented medical or contact data.
abstract final class NomadDemo {
  static const bool enabled = bool.fromEnvironment('NOMAD_DEMO');
}
