import '../models/models.dart';

/// Access rules for the single-user, shared Windows workstation build.
///
/// This build intentionally has no separate accounts or permission tiers:
/// the person operating this Windows workstation has the full local admin
/// and department-director capabilities.
class LocalWorkspacePolicy {
  LocalWorkspacePolicy._();

  static const bool isSharedWorkstation = true;
  static const bool isHeadOfDept = true;
  static const bool isSystemAdmin = true;
  static const UserRoleType currentRole = UserRoleType.director;
}
