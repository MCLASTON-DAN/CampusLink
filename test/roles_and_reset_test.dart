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
        if (p.isAccount) {
          expect(p.scopes, isEmpty, reason: p.key);
          expect(p.accountRole, 'staff', reason: p.key);
        } else {
          expect(p.scopes, isNotEmpty, reason: p.key);
          expect(p.scopes.every(kScopeLabels.containsKey), isTrue, reason: p.key);
          expect(p.defaultTitle, isNotNull, reason: p.key);
        }
        // "Lead" is exactly: can appoint others, or reaches the whole app.
        expect(p.isLead, p.isAccount || p.scopes.contains('manage_members'), reason: p.key);
      }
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
      await fails(r.community.assignRole(userId: 'local-ruth', presetKey: 'staff'), 'super admin');
      final team = await r.community.team();
      expect(team.every((m) => m.accountRole == null), isTrue, reason: 'only the super admin sees account roles');
    });

    test('nobody gives themselves a role; plain students give none', () async {
      final r = await repoAs('super@x.ug');
      await fails(r.community.assignRole(userId: 'local-super@x.ug', presetKey: 'guild_minister'), 'yourself');
      final s = await repoAs('student@x.ug');
      await fails(s.community.assignRole(userId: 'local-ruth', presetKey: 'guild_minister'));
    });

    test('staff access: super admin gives it once and can take it back', () async {
      final r = await repoAs('super@x.ug');
      await r.community.assignRole(userId: 'local-brian', presetKey: 'staff');
      await fails(r.community.assignRole(userId: 'local-brian', presetKey: 'staff'), 'already');
      expect((await r.community.team()).firstWhere((m) => m.userId == 'local-brian').hasStaffAccess, isTrue);
      await r.community.removeStaffAccess('local-brian');
      expect((await r.community.team()).any((m) => m.userId == 'local-brian'), isFalse);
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
