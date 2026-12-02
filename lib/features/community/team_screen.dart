import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/layout.dart';
import '../../data/community_models.dart';
import '../../data/community_repository.dart';
import '../../data/providers.dart';
import '../../widgets/badge.dart';
import '../../widgets/common.dart';
import '../../widgets/person_picker.dart';
import '../timetable/exam_import.dart' show ExamImporter;

/// Team & roles: give someone a ready-made role in one tap, and see who holds
/// which role now.
///
/// Each role is a fixed bundle stored in the database (0034_role_presets.sql),
/// so nobody can tick one box too many and make a student an office lead by
/// accident. Lead roles (they can appoint others) and staff access are for
/// the super admin only; office leads give the other roles of their office.
/// Ticking rights one by one is still possible under "Custom appointment".
final rolePresetsProvider = FutureProvider.autoDispose((ref) => ref.watch(communityProvider).rolePresets());
final teamProvider = FutureProvider.autoDispose((ref) => ref.watch(communityProvider).team());

/// Look of each role family: the same colours as the verified ticks.
({IconData icon, Color color}) roleLook(String? kind,
    {bool account = false, String? power, bool lecturer = false, bool department = false}) {
  if (lecturer) return (icon: Icons.school_rounded, color: const Color(0xFFF2780C));
  if (department) return (icon: Icons.account_tree_rounded, color: const Color(0xFF0D9488));
  if (power != null) {
    return switch (power) {
      'moderate' => (icon: Icons.shield_rounded, color: const Color(0xFF0B6BCB)),
      'directory' => (icon: Icons.map_rounded, color: const Color(0xFF0B6BCB)),
      _ => (icon: Icons.campaign_rounded, color: const Color(0xFF0B6BCB)),
    };
  }
  if (account) return (icon: Icons.admin_panel_settings_rounded, color: const Color(0xFF0B6BCB));
  return switch (kind) {
    'guild' => (icon: Icons.account_balance_rounded, color: const Color(0xFF14A44D)),
    'press' => (icon: Icons.newspaper_rounded, color: const Color(0xFF7C3AED)),
    'administration' => (icon: Icons.apartment_rounded, color: const Color(0xFFE0245E)),
    _ => (icon: Icons.badge_rounded, color: const Color(0xFF64748B)),
  };
}

({IconData icon, Color color}) lookOf(RolePreset p) =>
    roleLook(p.publisherKind, account: p.isAccount, power: p.power, lecturer: p.isLecturer, department: p.isDepartment);

class TeamScreen extends ConsumerStatefulWidget {
  const TeamScreen({super.key});
  @override
  ConsumerState<TeamScreen> createState() => _TeamScreenState();
}

class _TeamScreenState extends ConsumerState<TeamScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(currentUserProvider).valueOrNull;
    final memsState = ref.watch(myMembershipsProvider);
    final presetsState = ref.watch(rolePresetsProvider);
    final teamState = ref.watch(teamProvider);
    final superAdmin = me?.isSuperAdmin ?? false;
    final ledKinds = {
      for (final m in memsState.valueOrNull ?? const <Membership>[])
        if (m.isActive && m.can('manage_members')) m.publisherKind
    };

    Widget page(Widget body) => Scaffold(appBar: AppBar(title: const Text('Team & roles')), body: body);

    // Only the first load shows a spinner; refreshes keep the page in place.
    if (me == null || !(memsState.hasValue || memsState.hasError) || !(presetsState.hasValue || presetsState.hasError)) {
      return page(const Center(child: CircularProgressIndicator()));
    }
    final directory = me.canEditDirectory;
    if (!superAdmin && ledKinds.isEmpty && !directory) {
      return page(const EmptyState(
          icon: Icons.lock_outline,
          title: 'Not allowed',
          subtitle: 'Only office leads, directory editors and the super admin give roles.'));
    }
    if (presetsState.hasError) {
      return page(EmptyState(
        icon: Icons.wifi_off_rounded,
        title: 'Could not load roles',
        subtitle: 'Check your internet and try again.',
        action: FilledButton(onPressed: () => ref.invalidate(rolePresetsProvider), child: const Text('Try again')),
      ));
    }

    final presets = [
      for (final p in presetsState.value!)
        if (superAdmin || (p.isOffice && !p.isLead && ledKinds.contains(p.publisherKind)) || (p.isLecturer && directory)) p
    ];
    final cols = ScreenSize.of(context).columns(compact: 1, medium: 2, expanded: 3, large: 3);
    final team = teamState.valueOrNull ?? const <TeamMember>[];
    final q = _q.trim().toLowerCase();
    final shown = q.isEmpty
        ? team
        : team
            .where((t) =>
                t.fullName.toLowerCase().contains(q) ||
                (t.username ?? '').contains(q.replaceAll('@', '')) ||
                t.offices.any((o) => o.title.toLowerCase().contains(q)))
            .toList();

    Future<void> reload() async {
      ref.invalidate(teamProvider);
      ref.invalidate(myMembershipsProvider);
    }

    return page(RefreshIndicator(
      onRefresh: reload,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
        Text('Give someone a role', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text('Each role comes with fixed rights. Tap a role, then pick the person.',
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols, mainAxisSpacing: 10, crossAxisSpacing: 10, mainAxisExtent: 148),
          itemCount: presets.length,
          itemBuilder: (_, i) => _RoleCard(
            preset: presets[i],
            onTap: () async {
              if (await giveRole(context, ref, presets[i])) reload();
            },
          ),
        ),
        const SizedBox(height: 24),
        Row(children: [
          Expanded(
            child: Text('Current team${team.isEmpty ? '' : ' (${team.length})'}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          ),
          if (superAdmin || ledKinds.isNotEmpty)
            TextButton.icon(
              onPressed: () => context.push('/members'),
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: const Text('Terms & custom'),
            ),
        ]),
        if (directory)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => context.push('/departments'),
              icon: const Icon(Icons.account_tree_rounded, size: 18),
              label: const Text('Departments and heads'),
            ),
          ),
        if (team.length > 6) ...[
          const SizedBox(height: 6),
          TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search name, @username or position'),
            onChanged: (v) => setState(() => _q = v),
          ),
        ],
        const SizedBox(height: 8),
        teamState.when(
          loading: () => const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator())),
          error: (_, __) => Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              const Expanded(child: Text('Could not load the team.')),
              TextButton(onPressed: reload, child: const Text('Try again')),
            ]),
          ),
          data: (_) => shown.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(q.isEmpty ? 'Nobody holds a role yet. Tap a role above.' : 'Nobody matches "$_q".'),
                )
              : Column(children: [
                  for (final t in shown)
                    _MemberTile(
                      member: t,
                      onTap: () async {
                        if (await _manage(context, ref, t, presets, superAdmin: superAdmin, directory: directory)) reload();
                      },
                    ),
                ]),
        ),
      ]),
    ));
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({required this.preset, required this.onTap});
  final RolePreset preset;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final look = lookOf(preset);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: look.color.withValues(alpha: 0.14),
                child: Icon(look.icon, color: look.color, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child:
                    Text(preset.label, style: const TextStyle(fontWeight: FontWeight.w800), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (preset.isLead) _Pill(preset.isOffice ? 'Lead' : (preset.isDepartment ? 'Approves' : 'Staff'), look.color),
              if (preset.isLecturer) _Pill('No end date', look.color),
              Icon(Icons.add_circle_outline_rounded, color: look.color),
            ]),
            const SizedBox(height: 10),
            Expanded(
              child: Text(preset.description,
                  style: TextStyle(color: muted, fontSize: 13, height: 1.3), maxLines: 4, overflow: TextOverflow.ellipsis),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.color);
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700)),
      );
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({required this.member, required this.onTap});
  final TeamMember member;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = member;
    final badge = t.offices.isEmpty ? null : t.offices.first.badge;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PersonAvatar(name: t.fullName, url: t.avatar),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                NameWithBadge(t.fullName, badge, style: const TextStyle(fontWeight: FontWeight.w700)),
                if (t.username != null)
                  Text('@${t.username}', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  if (t.isSuperAdmin) _Pill('Super admin', roleLook(null, account: true).color),
                  if (t.hasStaffAccess) _Pill('All staff powers', roleLook(null, account: true).color),
                  for (final p in t.powers) _Pill(kPowerLabels[p] ?? p, roleLook(null, power: p).color),
                  if (t.isLecturer) _Pill('Lecturer · ${t.units.join(', ')}', roleLook(null, lecturer: true).color),
                  for (final h in t.heads) _Pill('Head · ${h.name}', roleLook(null, department: true).color),
                  for (final o in t.offices)
                    _Pill('${o.title} · until ${DateFormat('d MMM y').format(o.expiresAt.toLocal())}', roleLook(o.publisherKind).color),
                ]),
              ]),
            ),
            const Icon(Icons.more_vert_rounded),
          ]),
        ),
      ),
    );
  }
}

/// Picks a person (unless given) and gives them [preset]. True when done.
/// [departmentId] preselects the department for Head of department.
Future<bool> giveRole(BuildContext context, WidgetRef ref, RolePreset preset, {PersonHit? person, String? departmentId}) async {
  final api = ref.read(communityProvider);
  final who = person ?? await pickPerson(context, api, title: 'Who gets "${preset.label}"?');
  if (who == null || !context.mounted) return false;
  final done = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _AssignSheet(api: api, preset: preset, person: who, departmentId: departmentId),
  );
  if (done == null || !context.mounted) return false;
  showSnack(context, done);
  return true;
}

class _AssignSheet extends StatefulWidget {
  const _AssignSheet({required this.api, required this.preset, required this.person, this.departmentId});
  final CommunityApi api;
  final RolePreset preset;
  final PersonHit person;
  final String? departmentId;
  @override
  State<_AssignSheet> createState() => _AssignSheetState();
}

class _AssignSheetState extends State<_AssignSheet> {
  late final _title = TextEditingController(text: widget.preset.defaultTitle ?? '');
  late int _months = widget.preset.defaultMonths;
  final _units = TextEditingController();
  List<Department> _depts = const [];
  late String? _dept = widget.departmentId;
  List<Publisher> _offices = const [];
  String? _office;
  bool _understood = false;
  bool _busy = false;
  String? _error;

  RolePreset get p => widget.preset;

  @override
  void initState() {
    super.initState();
    if (p.isDepartment) {
      widget.api.departments().then((all) {
        if (mounted) setState(() => _depts = all);
      }).catchError((_) {});
    }
    if (p.isOffice) {
      widget.api.publishers().then((all) {
        if (!mounted) return;
        setState(() {
          _offices = all.where((o) => o.kind == p.publisherKind).toList();
          if (_offices.length == 1) _office = _offices.single.id;
        });
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _units.dispose();
    super.dispose();
  }

  /// Unit codes typed for a lecturer ("BIT1101, BSE 1203 / DDA1204").
  /// Empty when any part is not a unit code, so mistakes are never saved.
  List<String> get _unitCodes => ExamImporter.courseCodes(_units.text.replaceAll('\n', ','));

  bool get _ready =>
      !_busy &&
      (!p.isLead || _understood) &&
      switch (p.grants) {
        'office' => _title.text.trim().length >= 3 && _title.text.trim().length <= 80 && (_offices.length < 2 || _office != null),
        'lecturer' => _unitCodes.isNotEmpty,
        'department' => _dept != null,
        _ => true,
      };

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final msg = await widget.api.assignRole(
        userId: widget.person.id,
        presetKey: p.key,
        title: p.isOffice ? _title.text.trim() : null,
        months: p.isOffice ? _months : null,
        publisherId: _offices.length > 1 ? _office : null,
        units: p.isLecturer ? _unitCodes : null,
        departmentId: p.isDepartment ? _dept : null,
      );
      if (mounted) Navigator.pop(context, msg);
    } on CommunityException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = lookOf(p);
    final theme = Theme.of(context);
    final rights = switch (p.grants) {
      'power' => kPowerRights[p.power] ?? const <String>[],
      'lecturer' => kLecturerRights,
      'department' => kHeadRights,
      'account' => const ['Every staff power: moderate, edit the directory, announce'],
      _ => [for (final s in p.scopes) kScopeLabels[s] ?? s],
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            CircleAvatar(backgroundColor: look.color.withValues(alpha: 0.14), child: Icon(look.icon, color: look.color)),
            const SizedBox(width: 12),
            Expanded(child: Text('Give role: ${p.label}', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
          ]),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: PersonAvatar(name: widget.person.fullName, url: widget.person.avatar),
            title: NameWithBadge(widget.person.fullName, widget.person.badge),
            subtitle: Text([
              if (widget.person.username != null) '@${widget.person.username}',
              if (widget.person.officeTitle != null) 'Now: ${widget.person.officeTitle}',
            ].join(' · ')),
          ),
          const SizedBox(height: 4),
          Text('They will be able to:', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          for (final r in rights)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(children: [
                Icon(Icons.check_circle_rounded, size: 18, color: look.color),
                const SizedBox(width: 8),
                Expanded(child: Text(r)),
              ]),
            ),
          if (p.isDepartment) ...[
            const SizedBox(height: 14),
            if (_depts.isEmpty)
              const Text('No departments yet. Add one first in Departments.')
            else
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _depts.any((d) => d.id == _dept) ? _dept : null,
                decoration: const InputDecoration(labelText: 'Department'),
                items: [
                  for (final d in _depts)
                    DropdownMenuItem(
                      value: d.id,
                      child: Text('${d.name}${d.prefixes.isEmpty ? '' : ' (${d.prefixes.join(', ')})'}', overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => _dept = v),
              ),
          ],
          if (p.isLecturer) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _units,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.characters,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Units they teach',
                hintText: 'BIT1101, BSE1203',
                helperText: 'Separate with commas. A shared unit: list every code it uses.',
                errorText: _units.text.trim().isNotEmpty && _unitCodes.isEmpty ? 'Check the codes, e.g. BIT1101' : null,
              ),
            ),
            if (_unitCodes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [for (final c in _unitCodes) Chip(label: Text(c))]),
            ],
            const SizedBox(height: 8),
            Text(
                'No end date: it stays until you remove them (left, resigned, contract ended). '
                'Adding units to someone who already teaches keeps their other units.',
                style: theme.textTheme.bodySmall),
          ],
          if (p.isOffice) ...[
            const SizedBox(height: 14),
            if (_offices.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _office,
                  decoration: const InputDecoration(labelText: 'Office'),
                  items: [for (final o in _offices) DropdownMenuItem(value: o.id, child: Text(o.name))],
                  onChanged: (v) => setState(() => _office = v),
                ),
              ),
            TextField(
              controller: _title,
              maxLength: 80,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Position', helperText: 'Shown next to their name, e.g. Minister of ICT'),
            ),
            const SizedBox(height: 8),
            Text('Term', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 3, label: Text('3 months')),
                ButtonSegment(value: 6, label: Text('6 months')),
                ButtonSegment(value: 12, label: Text('12 months')),
              ],
              selected: {_months},
              onSelectionChanged: (v) => setState(() => _months = v.first),
            ),
            const SizedBox(height: 8),
            Text('If they already hold a role in this office, this one replaces it. The record keeps both.',
                style: theme.textTheme.bodySmall),
          ],
          if (p.isLead) ...[
            const SizedBox(height: 14),
            Material(
              color: Colors.amber.withValues(alpha: 0.14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Colors.amber.withValues(alpha: 0.5)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.warning_amber_rounded, color: Colors.amber),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(
                            p.isOffice ? 'This is a lead role' : (p.isDepartment ? 'This approves lecturers' : 'This is a staff power'),
                            style: const TextStyle(fontWeight: FontWeight.w800))),
                  ]),
                  const SizedBox(height: 6),
                  Text(p.isOffice
                      ? 'They will be able to appoint and end the terms of other members of this office.'
                      : p.isDepartment
                          ? 'They decide which lecturers teach this department\'s units. No end date; you can remove it here.'
                          : 'It works across the whole app and has no end date. Give it only to staff you trust. '
                              'You can take it back here at any time, and every change is logged.'),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _understood,
                    onChanged: (v) => setState(() => _understood = v ?? false),
                    title: Text('I trust ${widget.person.fullName.split(' ').first} with this'),
                  ),
                ]),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel'))),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: _ready ? _save : null,
                child: _busy
                    ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Give role'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// What can be done for one team member. True when something changed.
Future<bool> _manage(BuildContext context, WidgetRef ref, TeamMember t, List<RolePreset> presets,
    {required bool superAdmin, required bool directory}) async {
  final api = ref.read(communityProvider);
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        ListTile(
          leading: PersonAvatar(name: t.fullName, url: t.avatar),
          title: Text(t.fullName, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: t.username == null ? null : Text('@${t.username}'),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.add_circle_outline_rounded),
          title: const Text('Give another role'),
          onTap: () => Navigator.pop(ctx, 'give'),
        ),
        for (final o in t.offices)
          ListTile(
            leading: Icon(Icons.logout_rounded, color: roleLook(o.publisherKind).color),
            title: Text('End role: ${o.title}'),
            subtitle: Text(o.publisherName),
            onTap: () => Navigator.pop(ctx, 'end:${o.membershipId}'),
          ),
        if (directory && t.isLecturer) ...[
          ListTile(
            leading: Icon(Icons.post_add_rounded, color: roleLook(null, lecturer: true).color),
            title: const Text('Add units they teach'),
            subtitle: Text('Now: ${t.units.join(', ')}'),
            onTap: () => Navigator.pop(ctx, 'units'),
          ),
          for (final u in t.units)
            ListTile(
              leading: Icon(Icons.remove_circle_outline_rounded, color: roleLook(null, lecturer: true).color),
              title: Text('Remove unit $u'),
              onTap: () => Navigator.pop(ctx, 'unit:$u'),
            ),
          ListTile(
            leading: Icon(Icons.person_remove_rounded, color: roleLook(null, lecturer: true).color),
            title: const Text('Remove as lecturer'),
            subtitle: const Text('Left, resigned, contract ended or let go'),
            onTap: () => Navigator.pop(ctx, 'unlecturer'),
          ),
        ],
        if (superAdmin)
          for (final h in t.heads)
            ListTile(
              leading: Icon(Icons.remove_moderator_rounded, color: roleLook(null, department: true).color),
              title: Text('Remove as head of ${h.name}'),
              onTap: () => Navigator.pop(ctx, 'head:${h.id}'),
            ),
        if (superAdmin)
          for (final pw in t.powers)
            ListTile(
              leading: Icon(Icons.remove_moderator_rounded, color: roleLook(null, power: pw).color),
              title: Text('Remove ${kPowerLabels[pw] ?? pw}'),
              onTap: () => Navigator.pop(ctx, 'power:$pw'),
            ),
        if (superAdmin && t.hasStaffAccess)
          ListTile(
            leading: const Icon(Icons.remove_moderator_rounded, color: Colors.red),
            title: const Text('Remove staff access'),
            subtitle: const Text('Back to a normal student account'),
            onTap: () => Navigator.pop(ctx, 'unstaff'),
          ),
        if (t.offices.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.event_repeat_rounded),
            title: const Text('Renew a term or remove for misconduct'),
            onTap: () => Navigator.pop(ctx, 'terms'),
          ),
      ]),
    ),
  );
  if (action == null || !context.mounted) return false;

  final person = PersonHit(id: t.userId, fullName: t.fullName, username: t.username, avatar: t.avatar);
  if (action == 'give') {
    final preset = await showModalBottomSheet<RolePreset>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final p in presets)
            ListTile(
              leading: Icon(lookOf(p).icon, color: lookOf(p).color),
              title: Text(p.label),
              subtitle: Text(p.description, maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.pop(ctx, p),
            ),
        ]),
      ),
    );
    if (preset == null || !context.mounted) return false;
    return giveRole(context, ref, preset, person: person);
  }
  if (action == 'terms') {
    context.push('/members');
    return false;
  }
  if (action == 'units') {
    final lecturer = presets.where((p) => p.isLecturer).firstOrNull;
    if (lecturer == null) return false;
    return giveRole(context, ref, lecturer, person: person);
  }
  if (action == 'unlecturer') {
    final reason = await _askReason(
      context,
      title: 'Remove ${t.fullName} as lecturer?',
      message: 'They stop teaching ${t.units.join(', ')} on CampusLink and lose the orange tick. '
          'Messages they already sent stay.',
      reasons: const ['Left the university', 'Resigned', 'Contract ended', 'Let go'],
      footnote: 'The reason is kept in the access log and sent to them.',
      confirm: 'Remove',
    );
    if (reason == null || !context.mounted) return false;
    return _try(context, () => api.endLecturer(t.userId, reason: reason), 'Lecturer removed');
  }
  if (action.startsWith('unit:')) {
    final u = action.substring(5);
    final ok = await _confirm(context, 'Remove $u from ${t.fullName}?',
        'They stop messaging $u students. Their other units stay. Messages they already sent stay.');
    if (!ok || !context.mounted) return false;
    return _try(context, () => api.removeLecturerUnit(t.userId, u), '$u removed');
  }
  if (action.startsWith('head:')) {
    final h = t.heads.firstWhere((x) => 'head:${x.id}' == action);
    final ok = await _confirm(context, 'Remove ${t.fullName} as head of ${h.name}?',
        'Unit requests for ${h.name} stop going to them. With no head left, directory editors decide.');
    if (!ok || !context.mounted) return false;
    return _try(context, () => api.removeDepartmentHead(t.userId, h.id), 'Head removed');
  }
  if (action.startsWith('power:')) {
    final pw = action.substring(6);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${kPowerLabels[pw] ?? pw}?'),
        content: Text('${t.fullName} can no longer: ${(kPowerRights[pw] ?? const []).join('; ').toLowerCase()}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
    return _try(context, () => api.removeStaffPower(t.userId, pw), '${kPowerLabels[pw] ?? pw} removed');
  }
  if (action == 'unstaff') {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove staff access?'),
        content: Text('${t.fullName} goes back to a normal student account. Their office roles, if any, stay.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
    return _try(context, () => api.removeStaffAccess(t.userId), 'Staff access removed');
  }
  if (action.startsWith('end:')) {
    final office = t.offices.firstWhere((o) => 'end:${o.membershipId}' == action);
    final reason = await _endReason(context, t.fullName, office);
    if (reason == null || !context.mounted) return false;
    return _try(context, () => api.endTerm(office.membershipId, kind: 'early', reason: reason), 'Role ended');
  }
  return false;
}

Future<bool> _confirm(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    ) ==
    true;

Future<bool> _try(BuildContext context, Future<void> Function() f, String ok) async {
  try {
    await f();
    if (context.mounted) showSnack(context, ok);
    return true;
  } on CommunityException catch (e) {
    if (context.mounted) showSnack(context, e.message);
    return false;
  }
}

/// Why a role ends. The reason is shown in the public office record.
Future<String?> _endReason(BuildContext context, String name, TeamOffice office) => _askReason(
      context,
      title: 'End ${office.title}?',
      message: '$name stops being ${office.title} now. Their badge goes away; their old posts stay.',
      reasons: const ['Resigned', 'Reshuffle', 'Graduated / left the university', 'Health or personal reasons'],
      footnote: 'The reason is shown publicly in the office record.',
      confirm: 'End role',
    );

/// Pick a reason (or type one) before ending something. Null = cancelled.
Future<String?> _askReason(
  BuildContext context, {
  required String title,
  required String message,
  required List<String> reasons,
  required String footnote,
  required String confirm,
}) {
  var pick = reasons.first;
  final other = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(message),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final r in [...reasons, 'Other'])
                ChoiceChip(label: Text(r), selected: pick == r, onSelected: (_) => set(() => pick = r)),
            ]),
            if (pick == 'Other') TextField(controller: other, decoration: const InputDecoration(labelText: 'Reason')),
            const SizedBox(height: 8),
            Text(footnote, style: const TextStyle(fontSize: 12)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final r = pick == 'Other' ? other.text.trim() : pick;
              if (r.length < 3) return;
              Navigator.pop(ctx, r);
            },
            child: Text(confirm),
          ),
        ],
      ),
    ),
  );
}
