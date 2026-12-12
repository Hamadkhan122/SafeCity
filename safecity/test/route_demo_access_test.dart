import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/route_demo_access.dart';

void main() {
  test('Demo mode defaults off even with no Firebase instance', () {
    expect(RouteDemoAccess.enabled, isFalse);
    expect(const DemoAccessState().allows('team'), isFalse);
  });
  test('Only boolean custom claim grants access', () {
    expect(DemoAccessState.grants({'demoAccess': true}), isTrue);
    expect(DemoAccessState.grants({'demoAccess': 'true'}), isFalse);
    expect(DemoAccessState.grants({'demoAccess': false}), isFalse);
    expect(DemoAccessState.grants(null), isFalse);
  });
  test('Authorized account must explicitly enable demo mode', () {
    const off = DemoAccessState(uid: 'team', authorized: true);
    expect(off.allows('team'), isFalse);
    const on = DemoAccessState(uid: 'team', authorized: true, enabled: true);
    expect(on.allows('team'), isTrue);
    expect(on.allows('other'), isFalse);
    expect(on.allows(null), isFalse);
  });
  test('Revoked permission overrides any local enabled state', () {
    const revoked = DemoAccessState(uid: 'team', enabled: true);
    expect(revoked.allows('team'), isFalse);
  });
}
