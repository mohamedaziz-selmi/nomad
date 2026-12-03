import 'package:nomad_core/nomad_core.dart';

/// Authorization seam until account roles are available from the auth backend.
abstract interface class FeedbackPermissionService {
  bool canManageQuality(NomadSession? session);
}

/// Safe default: a traveler is never promoted to staff implicitly.
class DenyFeedbackStaffAccess implements FeedbackPermissionService {
  const DenyFeedbackStaffAccess();

  @override
  bool canManageQuality(NomadSession? session) => false;
}
