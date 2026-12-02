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
({IconData icon, Color color}) roleLook(String? kind, {bool account = false}) {
  if (account) return (icon: Icons.admin_panel_settings_rounded, color: const Color(0xFF0B6BCB));
  return switch (kind) {
    'guild' => (icon: Icons.account_balance_rounded, color: const Color(0xFF14A44D)),
    'press' => (icon: Icons.newspaper_rounded, color: const Color(0xFF7C3AED)),
    'administration' => (icon: Icons.apartment_rounded, color: const Color(0xFFE0245E)),
    _ => (icon: Icons.badge_rounded, color: const Color(0xFF64748B)),
  };
}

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
    if (!superAdmin && ledKinds.isEmpty) {
      return page(
          const EmptyState(icon: Icons.lock_outline, title: 'Not allowed', subtitle: 'Only office leads and the super admin give roles.'));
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
        if (superAdmin || (!p.isLead && ledKinds.contains(p.publisherKind))) p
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
          TextButton.icon(
            onPressed: () => context.push('/members'),
            icon: const Icon(Icons.tune_rounded, size: 18),
            label: const Text('Terms & custom'),
          ),
        ]),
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
                        if (await _manage(context, ref, t, presets, superAdmin: superAdmin)) reload();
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
    final look = roleLook(preset.publisherKind, account: preset.isAccount);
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
              if (preset.isLead) _Pill(preset.isAccount ? 'Whole app' : 'Lead', look.color),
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
                  if (t.hasStaffAccess) _Pill('Staff & admin', roleLook(null, account: true).color),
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
Future<bool> giveRole(BuildContext context, WidgetRef ref, RolePreset preset, {PersonHit? person}) async {
  final api = ref.read(communityProvider);
  final who = person ?? await pickPerson(context, api, title: 'Who gets "${preset.label}"?');
  if (who == null || !context.mounted) return false;
  final done = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _AssignSheet(api: api, preset: preset, person: who),
  );
  if (done == null || !context.mounted) return false;
  showSnack(context, done);
  return true;
}

class _AssignSheet extends StatefulWidget {
  const _AssignSheet({required this.api, required this.preset, required this.person});
  final CommunityApi api;
  final RolePreset preset;
  final PersonHit person;
  @override
  State<_AssignSheet> createState() => _AssignSheetState();
}

class _AssignSheetState extends State<_AssignSheet> {
  late final _title = TextEditingController(text: widget.preset.defaultTitle ?? '');
  late int _months = widget.preset.defaultMonths;
  List<Publisher> _offices = const [];
  String? _office;
  bool _understood = false;
  bool _busy = false;
  String? _error;

  RolePreset get p => widget.preset;

  @override
  void initState() {
    super.initState();
    if (!p.isAccount) {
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
    super.dispose();
  }

  bool get _ready =>
      !_busy &&
      (!p.isLead || _understood) &&
      (p.isAccount || (_title.text.trim().length >= 3 && _title.text.trim().length <= 80 && (_offices.length < 2 || _office != null)));

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final msg = await widget.api.assignRole(
        userId: widget.person.id,
        presetKey: p.key,
        title: p.isAccount ? null : _title.text.trim(),
        months: p.isAccount ? null : _months,
        publisherId: _offices.length > 1 ? _office : null,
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
    final look = roleLook(p.publisherKind, account: p.isAccount);
    final theme = Theme.of(context);
    final rights = p.isAccount
        ? const [
            'Post university announcements',
            'Close reports and moderate posts',
            'Edit offices, campuses and lecturers',
            'See the admin dashboard',
          ]
        : [for (final s in p.scopes) kScopeLabels[s] ?? s];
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
          if (!p.isAccount) ...[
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
                        child: Text(p.isAccount ? 'This reaches the whole app' : 'This is a lead role',
                            style: const TextStyle(fontWeight: FontWeight.w800))),
                  ]),
                  const SizedBox(height: 6),
                  Text(p.isAccount
                      ? 'Staff access is not tied to one office and has no end date. Give it only to university staff you trust. '
                          'You can take it back here at any time.'
                      : 'They will be able to appoint and end the terms of other members of this office.'),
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
Future<bool> _manage(BuildContext context, WidgetRef ref, TeamMember t, List<RolePreset> presets, {required bool superAdmin}) async {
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
              leading:
                  Icon(roleLook(p.publisherKind, account: p.isAccount).icon, color: roleLook(p.publisherKind, account: p.isAccount).color),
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
Future<String?> _endReason(BuildContext context, String name, TeamOffice office) {
  const reasons = ['Resigned', 'Reshuffle', 'Graduated / left the university', 'Health or personal reasons'];
  var pick = reasons.first;
  final other = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text('End ${office.title}?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$name stops being ${office.title} now. Their badge goes away; their old posts stay.'),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final r in [...reasons, 'Other'])
                ChoiceChip(label: Text(r), selected: pick == r, onSelected: (_) => set(() => pick = r)),
            ]),
            if (pick == 'Other') TextField(controller: other, decoration: const InputDecoration(labelText: 'Reason')),
            const SizedBox(height: 8),
            const Text('The reason is shown publicly in the office record.', style: TextStyle(fontSize: 12)),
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
            child: const Text('End role'),
          ),
        ],
      ),
    ),
  );
}
