import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/community_models.dart';
import '../../data/community_repository.dart';
import '../../data/providers.dart';
import '../../widgets/badge.dart';
import '../../widgets/common.dart';
import '../../widgets/section.dart';
import '../community/team_screen.dart' show giveRole, rolePresetsProvider, teamProvider;
import '../timetable/exam_import.dart' show ExamImporter;

// Lecturers ask for units; heads of department decide (0036).
//
// * My teaching (lecturer): the units I teach, "Stop teaching" (no approval:
//   giving up power is never risky), "Request a unit", my requests.
// * Unit requests (head of department / directory editor / super admin):
//   approve, or decline with a reason the lecturer sees.
// * Departments (directory editor / super admin): which unit codes belong to
//   which department, and its heads (appointed by the super admin).

final myUnitRequestsProvider = FutureProvider.autoDispose((ref) => ref.watch(communityProvider).myUnitRequests());
final unitRequestQueueProvider = FutureProvider.autoDispose((ref) => ref.watch(communityProvider).unitRequestQueue());
final departmentsProvider = FutureProvider.autoDispose((ref) => ref.watch(communityProvider).departments());

Future<bool> _try(BuildContext context, Future<Object?> Function() f, [String? ok]) async {
  try {
    final r = await f();
    if (context.mounted) showSnack(context, ok ?? (r is String ? r : 'Done'));
    return true;
  } on CommunityException catch (e) {
    if (context.mounted) showSnack(context, e.message);
    return false;
  }
}

// ------------------------------------------------------------ my teaching
class TeachingScreen extends ConsumerWidget {
  const TeachingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final units = ref.watch(teachingUnitsProvider);
    final requests = ref.watch(myUnitRequestsProvider);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    void reload() {
      ref.invalidate(teachingUnitsProvider);
      ref.invalidate(myUnitRequestsProvider);
    }

    final mine = units.valueOrNull ?? const <String>[];
    return Scaffold(
      appBar: AppBar(title: const Text('My teaching')),
      floatingActionButton: mine.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () async {
                if (await _requestUnit(context, ref)) reload();
              },
              icon: const Icon(Icons.add_rounded),
              label: const Text('Request a unit'),
            ),
      body: RefreshIndicator(
        onRefresh: () async => reload(),
        child: PageBody(maxWidth: 720, children: [
          Text(
            'Ask for a new unit and the head of its department decides. '
            'You can stop teaching a unit yourself at any time; messages you already sent stay.',
            style: TextStyle(color: muted),
          ),
          const SectionTitle('Units you teach'),
          ...units.when(
            loading: () => [const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))],
            error: (_, __) => [const Text('Could not load your units. Pull down to try again.')],
            data: (list) => list.isEmpty
                ? [const Text('You are not a lecturer yet. The super admin or a directory editor adds lecturers.')]
                : [
                    for (final c in list)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: const VerifiedBadge('orange', size: 22),
                          title: Text(c, style: const TextStyle(fontWeight: FontWeight.w800)),
                          trailing: TextButton(
                            onPressed: () async {
                              final last = list.length == 1;
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: Text('Stop teaching $c?'),
                                  content: Text(last
                                      ? 'This is your only unit: you will stop being a lecturer and lose the orange tick. '
                                          'To come back, ask the super admin or a directory editor.'
                                      : 'You will no longer message its students. Messages you already sent stay. '
                                          'To teach it again, request it.'),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Stop teaching')),
                                  ],
                                ),
                              );
                              if (ok != true || !context.mounted) return;
                              if (await _try(context, () => ref.read(communityProvider).dropMyUnit(c), 'You no longer teach $c')) reload();
                            },
                            child: const Text('Stop teaching'),
                          ),
                        ),
                      ),
                  ],
          ),
          ...requests.when(
            loading: () => const [],
            error: (_, __) => const [],
            data: (list) => list.isEmpty
                ? const []
                : [
                    const SectionTitle('Your requests'),
                    for (final r in list) _MyRequestTile(r: r, onChanged: reload),
                  ],
          ),
          const SizedBox(height: 80),
        ]),
      ),
    );
  }
}

class _MyRequestTile extends ConsumerWidget {
  const _MyRequestTile({required this.r, required this.onChanged});
  final UnitRequest r;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (label, color) = switch (r.status) {
      'pending' => ('Waiting for a decision', const Color(0xFFF59E0B)),
      'approved' => ('Approved', const Color(0xFF14A44D)),
      'declined' => ('Declined', const Color(0xFFE53935)),
      _ => ('Cancelled', const Color(0xFF64748B)),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(r.code, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text([
          '$label · ${DateFormat('d MMM').format(r.createdAt.toLocal())}',
          if (r.declineReason != null) 'Reason: ${r.declineReason}',
          if (r.note != null) 'Your note: ${r.note}',
        ].join('\n')),
        isThreeLine: r.declineReason != null || r.note != null,
        leading: Icon(Icons.circle, size: 12, color: color),
        trailing: r.isPending
            ? TextButton(
                onPressed: () async {
                  if (await _try(context, () => ref.read(communityProvider).cancelUnitRequest(r.id), 'Request cancelled')) onChanged();
                },
                child: const Text('Cancel'),
              )
            : null,
      ),
    );
  }
}

Future<bool> _requestUnit(BuildContext context, WidgetRef ref) async {
  final code = TextEditingController();
  final note = TextEditingController();
  final sent = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      final codes = ExamImporter.courseCodes(code.text);
      final ok = codes.length == 1;
      return Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Request a unit', style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text('The head of its department gets your request and decides.'),
          const SizedBox(height: 12),
          TextField(
            controller: code,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => set(() {}),
            decoration: InputDecoration(
              labelText: 'Unit code',
              hintText: 'BIT2105',
              errorText: code.text.trim().isNotEmpty && !ok ? 'One unit code, like BIT2105' : null,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: note,
            maxLength: 300,
            maxLines: 2,
            decoration:
                const InputDecoration(labelText: 'Note for the head (optional)', hintText: 'e.g. New this semester, shared with Dr. X'),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: ok
                ? () async {
                    final done = await _try(ctx, () => ref.read(communityProvider).requestUnit(codes.single, note: note.text));
                    if (done && ctx.mounted) Navigator.pop(ctx, true);
                  }
                : null,
            child: const Text('Send request'),
          ),
        ]),
      );
    }),
  );
  return sent == true;
}

// ------------------------------------------------------------ unit requests
class UnitRequestsScreen extends ConsumerWidget {
  const UnitRequestsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(unitRequestQueueProvider);
    void reload() {
      ref.invalidate(unitRequestQueueProvider);
      ref.invalidate(teamProvider);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Unit requests')),
      body: RefreshIndicator(
        onRefresh: () => pullRefresh(ref, [unitRequestQueueProvider.future]),
        child: PageBody(maxWidth: 720, children: [
          ...queue.when(
            loading: () => [const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))],
            error: (_, __) => [
              EmptyState(
                icon: Icons.wifi_off_rounded,
                title: 'Could not load requests',
                subtitle: 'Check your internet and try again.',
                action: FilledButton(onPressed: () => ref.invalidate(unitRequestQueueProvider), child: const Text('Try again')),
              ),
            ],
            data: (list) => list.isEmpty
                ? [
                    const EmptyState(
                      icon: Icons.inbox_rounded,
                      title: 'Nothing to decide',
                      subtitle: 'When a lecturer asks to teach a unit of your department, it shows here.',
                    ),
                  ]
                : [for (final r in list) _RequestCard(r: r, onDecided: reload)],
          ),
        ]),
      ),
    );
  }
}

class _RequestCard extends ConsumerWidget {
  const _RequestCard({required this.r, required this.onDecided});
  final UnitRequest r;
  final VoidCallback onDecided;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.read(communityProvider);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${r.lecturerName} asks to teach ${r.code}', style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(
            [
              if (r.lecturerUsername != null) '@${r.lecturerUsername}',
              r.departmentName ?? 'No department for this code yet',
              DateFormat('d MMM, HH:mm').format(r.createdAt.toLocal()),
            ].join(' · '),
            style: TextStyle(color: muted, fontSize: 13),
          ),
          if (r.currentUnits.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('Already teaches: ${r.currentUnits.join(', ')}', style: TextStyle(color: muted, fontSize: 13)),
          ],
          if (r.note != null) ...[
            const SizedBox(height: 8),
            Text('"${r.note}"'),
          ],
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final why = await _declineReason(context, r);
                  if (why == null || !context.mounted) return;
                  if (await _try(context, () => api.decideUnitRequest(r.id, approve: false, reason: why))) onDecided();
                },
                child: const Text('Decline'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: () async {
                  if (await _try(context, () => api.decideUnitRequest(r.id, approve: true))) onDecided();
                },
                child: const Text('Approve'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

Future<String?> _declineReason(BuildContext context, UnitRequest r) {
  const reasons = ['Already covered by another lecturer', 'Not in their department', 'Not this semester'];
  var pick = reasons.first;
  final other = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text('Decline ${r.code}?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${r.lecturerName} will see your reason. They can ask again after 7 days.'),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final x in [...reasons, 'Other'])
                ChoiceChip(label: Text(x), selected: pick == x, onSelected: (_) => set(() => pick = x)),
            ]),
            if (pick == 'Other') TextField(controller: other, decoration: const InputDecoration(labelText: 'Reason')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final why = pick == 'Other' ? other.text.trim() : pick;
              if (why.length < 3) return;
              Navigator.pop(ctx, why);
            },
            child: const Text('Decline'),
          ),
        ],
      ),
    ),
  );
}

// ------------------------------------------------------------ departments
class DepartmentsScreen extends ConsumerWidget {
  const DepartmentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(currentUserProvider).valueOrNull;
    final depts = ref.watch(departmentsProvider);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    if (me == null || !me.canEditDirectory) {
      return Scaffold(
        appBar: AppBar(title: const Text('Departments')),
        body: const EmptyState(
            icon: Icons.lock_outline, title: 'Not allowed', subtitle: 'Directory editors and the super admin manage departments.'),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Departments')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          if (await _editDepartment(context, ref, null)) ref.invalidate(departmentsProvider);
        },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add department'),
      ),
      body: RefreshIndicator(
        onRefresh: () => pullRefresh(ref, [departmentsProvider.future]),
        child: PageBody(maxWidth: 820, children: [
          Text(
            'A department owns the first letters of unit codes (BIT, BSE). Requests to teach its units go to its heads. '
            'With no head yet, directory editors decide.',
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 12),
          ...depts.when(
            loading: () => [const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))],
            error: (_, __) => [const Text('Could not load departments. Pull down to try again.')],
            data: (list) => list.isEmpty
                ? [const EmptyState(icon: Icons.account_tree_rounded, title: 'No departments yet', subtitle: 'Tap "Add department".')]
                : [
                    for (final d in list)
                      Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(child: Text(d.name, style: const TextStyle(fontWeight: FontWeight.w800))),
                              IconButton(
                                tooltip: 'Edit',
                                icon: const Icon(Icons.edit_rounded),
                                onPressed: () async {
                                  if (await _editDepartment(context, ref, d)) ref.invalidate(departmentsProvider);
                                },
                              ),
                            ]),
                            if (d.faculty != null) Text(d.faculty!, style: TextStyle(color: muted)),
                            const SizedBox(height: 6),
                            Wrap(spacing: 6, runSpacing: 6, children: [
                              for (final p in d.prefixes) Chip(label: Text('$p…'), visualDensity: VisualDensity.compact),
                              if (d.prefixes.isEmpty) Text('No unit codes yet', style: TextStyle(color: muted)),
                            ]),
                            const SizedBox(height: 8),
                            Text(
                              d.heads.isEmpty
                                  ? 'No head yet: directory editors decide its requests.'
                                  : 'Head: ${d.heads.map((h) => h.name).join(', ')}',
                              style: TextStyle(color: d.heads.isEmpty ? muted : null),
                            ),
                            if (me.isSuperAdmin && d.heads.length < 3)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: () async {
                                    final presets = await ref.read(rolePresetsProvider.future);
                                    final hod = presets.where((p) => p.isDepartment).firstOrNull;
                                    if (hod == null || !context.mounted) return;
                                    if (await giveRole(context, ref, hod, departmentId: d.id)) ref.invalidate(departmentsProvider);
                                  },
                                  icon: const Icon(Icons.person_add_alt_1_rounded),
                                  label: Text(d.heads.isEmpty ? 'Appoint head' : 'Add a deputy head'),
                                ),
                              ),
                          ]),
                        ),
                      ),
                  ],
          ),
          const SizedBox(height: 80),
        ]),
      ),
    );
  }
}

Future<bool> _editDepartment(BuildContext context, WidgetRef ref, Department? d) async {
  final name = TextEditingController(text: d?.name ?? '');
  final faculty = TextEditingController(text: d?.faculty ?? '');
  final prefixes = TextEditingController(text: d?.prefixes.join(', ') ?? '');
  List<String> parse() => [
        for (final p in prefixes.text.toUpperCase().split(RegExp(r'[\s,;/]+')))
          if (p.isNotEmpty) p
      ];
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      final codes = parse();
      final bad = codes.where((p) => !RegExp(r'^[A-Z]{2,6}$').hasMatch(p)).toList();
      final ok = name.text.trim().length >= 3 && bad.isEmpty;
      return Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(d == null ? 'Add department' : 'Edit department',
              style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          TextField(
            controller: name,
            onChanged: (_) => set(() {}),
            decoration: const InputDecoration(labelText: 'Name', hintText: 'Department of Information Technology'),
          ),
          const SizedBox(height: 8),
          TextField(
              controller: faculty,
              decoration: const InputDecoration(labelText: 'Faculty (optional)', hintText: 'Faculty of Science and Technology')),
          const SizedBox(height: 8),
          TextField(
            controller: prefixes,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => set(() {}),
            decoration: InputDecoration(
              labelText: 'Unit code letters',
              hintText: 'BIT, BSE',
              helperText: 'The letters its unit codes start with. Each belongs to one department only.',
              errorText: bad.isEmpty ? null : 'Letters only, 2 to 6 each: ${bad.join(', ')}',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: ok
                ? () async {
                    final done = await _try(
                        ctx,
                        () => ref.read(communityProvider).saveDepartment(
                            id: d?.id, name: name.text, faculty: faculty.text.trim().isEmpty ? null : faculty.text, prefixes: codes),
                        'Saved');
                    if (done && ctx.mounted) Navigator.pop(ctx, true);
                  }
                : null,
            child: const Text('Save'),
          ),
        ]),
      );
    }),
  );
  return saved == true;
}
