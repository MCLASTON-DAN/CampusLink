import 'package:campuslink/data/community_models.dart';
import 'package:campuslink/data/community_repository.dart';
import 'package:campuslink/data/local_repository.dart';
import 'package:campuslink/features/account/password_reset_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<LocalRepository> repoAs(String email) async {
  SharedPreferences.setMockInitialValues({});
  final r = LocalRepository(await SharedPreferences.getInstance());
  await r.signIn(email: email, password: 'password1');
  return r;
}

Future<void> fails(Future<dynamic> f, [String? contains]) async {
  await expectLater(
      f, throwsA(isA<CommunityException>().having((e) => e.message, 'message', contains == null ? anything : stringContainsInOrder([contains]))));
}

void main() {
  group('roles in one tap', () {
    test('every ready-made role is a fixed, valid bundle', () {
      for (final p in kDefaultRolePresets) {
        switch (p.grants) {
          case 'office':
            expect(p.scopes, isNotEmpty, reason: p.key);
            expect(p.scopes.every(kScopeLabels.containsKey), isTrue, reason: p.key);
            expect(p.defaultTitle, isNotNull, reason: p.key);
          case 'power':
            expect(p.scopes, isEmpty, reason: p.key);
            expect(kPowerRights.containsKey(p.power), isTrue, reason: p.key);
          case 'lecturer' || 'department':
            expect(p.scopes, isEmpty, reason: p.key);
          default:
            fail('unexpected role kind ${p.grants}');
        }
        // "Lead" = super admin only: appoints others, or a staff power.
        expect(p.isLead, p.isPower || p.isAccount || p.isDepartment || p.scopes.contains('manage_members'), reason: p.key);
      }
      expect(kDefaultRolePresets.where((p) => p.isAccount), isEmpty, reason: 'the all-in-one staff role is no longer offered');
      final minister = kDefaultRolePresets.firstWhere((p) => p.key == 'guild_minister');
      expect(minister.scopes, isNot(contains('manage_members')), reason: 'a minister must never be able to appoint');
    });

    test('super admin gives a guild role; it shows in the team with the right title', () async {
      final r = await repoAs('super@x.ug');
      final msg = await r.community.assignRole(userId: 'local-ruth', presetKey: 'guild_minister', title: 'Minister of ICT', months: 6);
      expect(msg, contains('Minister of ICT'));
      final t = (await r.community.team()).firstWhere((m) => m.userId == 'local-ruth');
      expect(t.offices.single.title, 'Minister of ICT');
      expect(t.offices.single.scopes, isNot(contains('manage_members')));
    });

    test('a new role in the same office replaces the old one (one active role per office)', () async {
      final r = await repoAs('super@x.ug');
      await r.community.assignRole(userId: 'local-ruth', presetKey: 'guild_minister', title: 'Minister of ICT');
      await r.community.assignRole(userId: 'local-ruth', presetKey: 'guild_lead');
      final t = (await r.community.team()).firstWhere((m) => m.userId == 'local-ruth');
      expect(t.offices.map((o) => o.title), ['Guild President']);
      await fails(r.community.assignRole(userId: 'local-ruth', presetKey: 'guild_lead'), 'already');
    });

    test('an office lead gives non-lead roles of their own office only', () async {
      final r = await repoAs('president@x.ug');
      await r.community.assignRole(userId: 'local-brian', presetKey: 'guild_minister');
      await fails(r.community.assignRole(userId: 'local-ruth', presetKey: 'guild_lead'), 'super admin');
      await fails(r.community.assignRole(userId: 'local-ruth', presetKey: 'newsroom_reporter'), 'offices you lead');
      await fails(r.community.assignRole(userId: 'local-ruth', presetKey: 'moderator'), 'super admin');
      await fails(r.community.assignRole(userId: 'local-ruth', presetKey: 'lecturer', units: ['BIT1101']), 'directory editor');
      final team = await r.community.team();
      expect(team.every((m) => m.accountRole == null), isTrue, reason: 'only the super admin sees account roles');
    });

    test('nobody gives themselves a role; plain students give none', () async {
      final r = await repoAs('super@x.ug');
      await fails(r.community.assignRole(userId: 'local-super@x.ug', presetKey: 'guild_minister'), 'yourself');
      final s = await repoAs('student@x.ug');
      await fails(s.community.assignRole(userId: 'local-ruth', presetKey: 'guild_minister'));
    });

    test('staff powers: super admin gives one exact power, once, and can take it back', () async {
      final r = await repoAs('super@x.ug');
      await r.community.assignRole(userId: 'local-brian', presetKey: 'moderator');
      await fails(r.community.assignRole(userId: 'local-brian', presetKey: 'moderator'), 'already');
      final t = (await r.community.team()).firstWhere((m) => m.userId == 'local-brian');
      expect(t.powers, ['moderate'], reason: 'a moderator gets moderation only, not announcements or the directory');
      await r.community.removeStaffPower('local-brian', 'moderate');
      expect((await r.community.team()).any((m) => m.userId == 'local-brian'), isFalse);
      await fails(r.community.removeStaffPower('local-brian', 'moderate'), 'do not have');
    });

    test('lecturer: units with no end date; removed with a reason when they leave', () async {
      final r = await repoAs('super@x.ug');
      await fails(r.community.assignRole(userId: 'local-ruth', presetKey: 'lecturer', units: []), 'unit code');
      final msg = await r.community.assignRole(userId: 'local-ruth', presetKey: 'lecturer', units: ['bit 1101', 'BSE1203']);
      expect(msg, contains('BIT1101'));
      await fails(r.community.assignRole(userId: 'local-ruth', presetKey: 'lecturer', units: ['BIT1101']), 'already teaches');
      await r.community.assignRole(userId: 'local-ruth', presetKey: 'lecturer', units: ['DDA1204']);
      final t = (await r.community.team()).firstWhere((m) => m.userId == 'local-ruth');
      expect(t.units, ['BIT1101', 'BSE1203', 'DDA1204'], reason: 'adding units keeps the old ones');
      await fails(r.community.endLecturer('local-ruth', reason: ''), 'reason');
      await r.community.endLecturer('local-ruth', reason: 'Contract ended');
      expect((await r.community.team()).any((m) => m.userId == 'local-ruth'), isFalse);
    });
  });

  group('my units', () {
    test('add, mark retake or finished, remove; only taking and retake get messages', () async {
      final r = await repoAs('student@x.ug');
      await r.community.addUnit('bit 1101', name: 'Intro to IT');
      await r.community.addUnit('MTH1201', status: 'retake');
      await fails(r.community.addUnit('x'), 'unit code');
      var units = await r.community.myUnits();
      expect(units.map((u) => u.code), ['BIT1101', 'MTH1201']);
      expect(units.every((u) => u.getsMessages), isTrue);
      await r.community.setUnitStatus('BIT1101', 'done');
      units = await r.community.myUnits();
      expect(units.firstWhere((u) => u.code == 'BIT1101').getsMessages, isFalse);
      expect(units.firstWhere((u) => u.code == 'MTH1201').status, 'retake');
      await r.community.removeUnit('MTH1201');
      expect((await r.community.myUnits()).map((u) => u.code), ['BIT1101']);
    });
  });

  group('password reset gate', () {
    test('keeps only the person who reset on the new-password form, and survives a reload', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final gate = PasswordResetGate.instance..load(prefs);
      await gate.clear();
      expect(gate.pendingFor('u1'), isFalse);
      var rings = 0;
      void count() => rings++;
      gate.addListener(count);
      await gate.start('u1');
      expect(gate.pendingFor('u1'), isTrue);
      expect(gate.pendingFor('u2'), isFalse, reason: 'another account on the same device is not affected');
      expect(gate.pendingFor(null), isFalse);
      gate.load(prefs); // page reload
      expect(gate.pendingFor('u1'), isTrue);
      await gate.clear();
      expect(gate.pendingFor('u1'), isFalse);
      expect(prefs.getString('campuslink.reset.pending'), isNull);
      expect(rings, 2, reason: 'the router re-checks on start and on clear');
      gate.removeListener(count);
    });
  });
}
