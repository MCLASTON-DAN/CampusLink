import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../data/providers.dart';
import '../../widgets/common.dart';

/// Staff side of the anonymous feedback form. Messages were saved but no
/// screen showed them, so nobody ever read them.
class FeedbackInboxScreen extends ConsumerStatefulWidget {
  const FeedbackInboxScreen({super.key});
  @override
  ConsumerState<FeedbackInboxScreen> createState() => _FeedbackInboxState();
}

class _FeedbackInboxState extends ConsumerState<FeedbackInboxScreen> {
  String? _topic;

  static (IconData, Color) _mood(String? s) => switch (s) {
        'positive' => (Icons.sentiment_satisfied_rounded, const Color(0xFF059669)),
        'negative' => (Icons.sentiment_dissatisfied_rounded, Brand.coral),
        _ => (Icons.sentiment_neutral_rounded, const Color(0xFF64748B)),
      };

  @override
  Widget build(BuildContext context) {
    final allowed = ref.watch(currentUserProvider).valueOrNull?.canModerate ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('Feedback')),
      body: !allowed
          ? const EmptyState(icon: Icons.lock_outline_rounded, title: 'Only staff who review feedback can read it')
          : AsyncBody(
              value: ref.watch(feedbackInboxProvider),
              onRetry: () => ref.invalidate(feedbackInboxProvider),
              builder: (all) {
                if (all.isEmpty) {
                  return const EmptyState(
                      icon: Icons.inbox_rounded, title: 'No feedback yet', subtitle: 'Students send it from Campus, Clubs & feedback.');
                }
                final counts = <String, int>{};
                for (final f in all) {
                  counts.update(f.topic, (n) => n + 1, ifAbsent: () => 1);
                }
                final topics = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
                final shown = _topic == null ? all : all.where((f) => f.topic == _topic).toList();
                return RefreshIndicator(
                  onRefresh: () => pullRefresh(ref, [feedbackInboxProvider.future]),
                  child: ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: shown.length + 1,
                    itemBuilder: (_, i) {
                      if (i == 0) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Wrap(spacing: 8, runSpacing: 4, children: [
                            ChoiceChip(label: Text('All (${all.length})'), selected: _topic == null, onSelected: (_) => setState(() => _topic = null)),
                            for (final t in topics)
                              ChoiceChip(label: Text('$t (${counts[t]})'), selected: _topic == t, onSelected: (_) => setState(() => _topic = t)),
                          ]),
                        );
                      }
                      final f = shown[i - 1];
                      final (icon, color) = _mood(f.sentiment);
                      return Card(
                        child: ListTile(
                          leading: Icon(icon, color: color),
                          title: Text(f.message),
                          subtitle: Text('${f.topic} · ${friendlyDate(f.createdAt)}'),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
    );
  }
}
