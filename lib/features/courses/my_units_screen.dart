import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/community_models.dart';
import '../../data/community_repository.dart';
import '../../data/providers.dart';
import '../../widgets/common.dart';
import '../../widgets/section.dart';
import '../timetable/exam_import.dart' show ExamImporter;

final myUnitsProvider = FutureProvider.autoDispose((ref) => ref.watch(communityProvider).myUnits());

/// My units: which course units a student is taking, retaking, finished or
/// no longer needs.
///
/// Lecturers' messages and exam alerts reach "Taking now" and "Retaking"
/// only (supabase/migrations/0035). Units on an imported timetable join as
/// "Taking now"; the student moves them on. A retake from an earlier year
/// can be added by hand and keeps its messages whatever the timetable says.
class MyUnitsScreen extends ConsumerWidget {
  const MyUnitsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final units = ref.watch(myUnitsProvider);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(title: const Text('My units')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _add(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add a unit'),
      ),
      body: RefreshIndicator(
        onRefresh: () => pullRefresh(ref, [myUnitsProvider.future]),
        child: PageBody(maxWidth: 720, children: [
          Text(
            'Lecturers\' messages and exam alerts reach the units you are taking or retaking. '
            'Mark a unit Finished or Not needed to stop them. Retaking a unit from an earlier year? Add it and choose Retaking.',
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 12),
          ...units.when(
            loading: () => [const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))],
            error: (_, __) => [
              EmptyState(
                icon: Icons.wifi_off_rounded,
                title: 'Could not load your units',
                subtitle: 'Check your internet and try again.',
                action: FilledButton(onPressed: () => ref.invalidate(myUnitsProvider), child: const Text('Try again')),
              ),
            ],
            data: (list) {
              if (list.isEmpty) {
                return [
                  const EmptyState(
                    icon: Icons.menu_book_rounded,
                    title: 'No units yet',
                    subtitle: 'Import your timetable, or tap "Add a unit".',
                  ),
                ];
              }
              final groups = <(String, List<StudentUnit>)>[
                ('Getting messages', list.where((u) => u.getsMessages).toList()),
                ('Finished', list.where((u) => u.status == 'done').toList()),
                ('Not needed', list.where((u) => u.status == 'dropped').toList()),
              ];
              return [
                for (final (title, items) in groups)
                  if (items.isNotEmpty) ...[
                    SectionTitle('$title (${items.length})'),
                    for (final u in items) _UnitTile(unit: u),
                  ],
                const SizedBox(height: 80),
              ];
            },
          ),
        ]),
      ),
    );
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AddUnitSheet(api: ref.read(communityProvider)),
    );
    if (added == true) ref.invalidate(myUnitsProvider);
  }
}

Color unitStatusColor(String s) => switch (s) {
      'taking' => const Color(0xFF14A44D),
      'retake' => const Color(0xFFF2780C),
      'done' => const Color(0xFF0B6BCB),
      _ => const Color(0xFF64748B),
    };

class _UnitTile extends ConsumerWidget {
  const _UnitTile({required this.unit});
  final StudentUnit unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = unitStatusColor(unit.status);
    Future<void> act(String v) async {
      final api = ref.read(communityProvider);
      try {
        if (v == 'remove') {
          await api.removeUnit(unit.code);
        } else {
          await api.setUnitStatus(unit.code, v);
        }
        ref.invalidate(myUnitsProvider);
        if (context.mounted) {
          showSnack(
              context,
              v == 'remove'
                  ? '${unit.code} removed'
                  : StudentUnit(code: unit.code, status: v).getsMessages
                      ? '${unit.code}: ${StudentUnit.label(v)}. You will get its messages.'
                      : '${unit.code}: ${StudentUnit.label(v)}. No more messages for it.');
        }
      } on CommunityException catch (e) {
        if (context.mounted) showSnack(context, e.message);
      }
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.14),
          child: Icon(unit.getsMessages ? Icons.notifications_active_rounded : Icons.notifications_off_rounded, color: color, size: 20),
        ),
        title: Text(unit.code, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text([if (unit.name != null) unit.name!, StudentUnit.label(unit.status)].join(' · ')),
        trailing: PopupMenuButton<String>(
          tooltip: 'Change',
          onSelected: act,
          itemBuilder: (_) => [
            for (final s in StudentUnit.statuses)
              CheckedPopupMenuItem(value: s, checked: unit.status == s, child: Text(StudentUnit.label(s))),
            const PopupMenuDivider(),
            const PopupMenuItem(value: 'remove', child: Text('Remove from my list')),
          ],
        ),
      ),
    );
  }
}

class _AddUnitSheet extends StatefulWidget {
  const _AddUnitSheet({required this.api});
  final CommunityApi api;
  @override
  State<_AddUnitSheet> createState() => _AddUnitSheetState();
}

class _AddUnitSheetState extends State<_AddUnitSheet> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  String _status = 'taking';
  bool _busy = false;
  String? _error;

  /// Exactly one valid unit code, or null.
  String? get _parsed {
    final c = ExamImporter.courseCodes(_code.text);
    return c.length == 1 ? c.single : null;
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.addUnit(_parsed!, name: _name.text, status: _status);
      if (mounted) Navigator.pop(context, true);
    } on CommunityException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final typed = _code.text.trim().isNotEmpty;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Add a unit', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Unit code',
              hintText: 'BIT1101',
              errorText: typed && _parsed == null ? 'One unit code, like BIT1101' : null,
            ),
          ),
          const SizedBox(height: 8),
          TextField(controller: _name, maxLength: 120, decoration: const InputDecoration(labelText: 'Unit name (optional)')),
          const SizedBox(height: 4),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'taking', label: Text('Taking now')),
              ButtonSegment(value: 'retake', label: Text('Retaking')),
            ],
            selected: {_status},
            onSelectionChanged: (v) => setState(() => _status = v.first),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy || _parsed == null ? null : _save,
            child: _busy ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Add'),
          ),
        ]),
      ),
    );
  }
}
