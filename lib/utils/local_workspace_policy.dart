import '../models/models.dart';

/// Access rules for the single-user, shared Windows workstation build.
class LocalWorkspacePolicy {
  LocalWorkspacePolicy._();

  static const bool isSharedWorkstation = true;
  static const bool isHeadOfDept = false;
  static const bool isSystemAdmin = true;
  static const UserRoleType currentRole = UserRoleType.technician;
}
