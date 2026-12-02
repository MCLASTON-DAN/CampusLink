import 'package:campuslink/data/community_models.dart';
import 'package:campuslink/data/community_repository.dart';
import 'package:campuslink/data/local_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> fails(Future<dynamic> f, String part) async {
  await expectLater(f, throwsA(isA<CommunityException>().having((e) => e.message, 'message', contains(part))));
}

/// One device, several people signing in one after another (demo mode).
class Campus {
  late LocalRepository repo;
  Future<void> start() async {
    SharedPreferences.setMockInitialValues({});
    repo = LocalRepository(await SharedPreferences.getInstance());
  }

  Future<CommunityApi> as(String email) async {
    await repo.signOut();
    await repo.signIn(email: email, password: 'password1');
    return repo.community;
  }
}

void main() {
  test('unit prefix and department ownership', () {
    expect(unitPrefix('bit 1101'), 'BIT');
    expect(unitPrefix('IRDS-316'), 'IRDS');
    const d = Department(id: 'd1', name: 'IT', prefixes: ['BIT', 'BSE']);
    expect(d.owns('BSE1203'), isTrue);
    expect(d.owns('MTH1101'), isFalse);
  });

  test('lecturer asks, head of department decides; with no head, the directory editor decides', () async {
    final c = Campus();
    await c.start();
    const lec = 'local-lec@x.ug', hod = 'local-hod@x.ug';

    var api = await c.as('super@x.ug');
    await api.saveDepartment(name: 'Department of IT', prefixes: ['bit', 'BSE']);
    await fails(api.saveDepartment(name: 'Another', prefixes: ['BIT']), 'already belong');
    final dept = (await api.departments()).single;
    await api.assignRole(userId: lec, presetKey: 'lecturer', units: ['BIT1101']);

    // A student who is not a lecturer cannot ask.
    api = await c.as('student@x.ug');
    await fails(api.requestUnit('BIT2105'), 'Only lecturers');

    api = await c.as('lec@x.ug');
    expect(await api.requestUnit('bit 2105', note: 'New this semester'), contains('BIT2105'));
    await fails(api.requestUnit('BIT2105'), 'already asked');
    await fails(api.requestUnit('BIT1101'), 'already teach');
    expect(await api.unitRequestQueue(), isEmpty, reason: 'nobody decides their own request');

    // No head yet: the super admin (and directory editors) see it.
    api = await c.as('super@x.ug');
    expect((await api.unitRequestQueue()).single.code, 'BIT2105');
    await api.assignRole(userId: hod, presetKey: 'head_of_department', departmentId: dept.id);
    expect((await api.departments()).single.heads.single.id, hod);

    // Now the head decides.
    api = await c.as('hod@x.ug');
    final q = await api.unitRequestQueue();
    expect(q.single.currentUnits, ['BIT1101'], reason: 'the head sees what they already teach');
    expect(await api.decideUnitRequest(q.single.id, approve: true), contains('now teaches BIT2105'));

    api = await c.as('lec@x.ug');
    expect((await api.myTeachingUnits())..sort(), ['BIT1101', 'BIT2105']);
    expect((await api.myUnitRequests()).single.status, 'approved');

    // Declined needs a reason, and blocks asking again for 7 days.
    await api.requestUnit('BSE1203');
    api = await c.as('hod@x.ug');
    final r2 = (await api.unitRequestQueue()).single;
    await fails(api.decideUnitRequest(r2.id, approve: false, reason: ''), 'reason');
    await api.decideUnitRequest(r2.id, approve: false, reason: 'Already covered by Dr X');
    api = await c.as('lec@x.ug');
    expect((await api.myUnitRequests()).first.declineReason, 'Already covered by Dr X');
    await fails(api.requestUnit('BSE1203'), '7 days');

    // Stopping a unit needs nobody's approval.
    await api.dropMyUnit('BIT1101');
    expect(await api.myTeachingUnits(), ['BIT2105']);
  });

  test('only the super admin appoints heads; at most 3 per department', () async {
    final c = Campus();
    await c.start();
    var api = await c.as('super@x.ug');
    await api.saveDepartment(name: 'Department of IT', prefixes: ['BIT']);
    final d = (await api.departments()).single;
    for (final u in ['local-a', 'local-b', 'local-c']) {
      await api.assignRole(userId: u, presetKey: 'head_of_department', departmentId: d.id);
    }
    await fails(api.assignRole(userId: 'local-d', presetKey: 'head_of_department', departmentId: d.id), '3 heads');
    await api.removeDepartmentHead('local-a', d.id);
    expect((await api.departments()).single.heads, hasLength(2));
    api = await c.as('president@x.ug');
    await fails(api.assignRole(userId: 'local-ruth', presetKey: 'head_of_department', departmentId: d.id), 'super admin');
  });
}
