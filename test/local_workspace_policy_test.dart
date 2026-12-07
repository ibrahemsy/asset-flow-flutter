import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/models/models.dart';
import 'package:asset_flow_flutter/utils/local_workspace_policy.dart';

void main() {
  group('LocalWorkspacePolicy', () {
    test('shared workstation exposes the full director and admin role', () {
      expect(LocalWorkspacePolicy.isSharedWorkstation, isTrue);
      expect(LocalWorkspacePolicy.isHeadOfDept, isTrue);
      expect(LocalWorkspacePolicy.isSystemAdmin, isTrue);
      expect(LocalWorkspacePolicy.currentRole, UserRoleType.director);
    });
  });
}
