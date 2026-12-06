import 'package:flutter_test/flutter_test.dart';
import 'package:asset_flow_flutter/models/models.dart';
import 'package:asset_flow_flutter/utils/local_workspace_policy.dart';

void main() {
  group('LocalWorkspacePolicy', () {
    test('shared workstation is not presented as department head', () {
      expect(LocalWorkspacePolicy.isSharedWorkstation, isTrue);
      expect(LocalWorkspacePolicy.isHeadOfDept, isFalse);
    });

    test('shared workstation retains full local administrator access', () {
      expect(LocalWorkspacePolicy.isSystemAdmin, isTrue);
    });

    test('shared workstation does not impersonate a department director', () {
      expect(LocalWorkspacePolicy.currentRole, UserRoleType.technician);
    });
  });
}
