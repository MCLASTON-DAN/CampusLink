import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../widgets/common.dart';

/// First-year buddy: the database picks the mentor with the fewest students,
/// tells both people and opens a private chat for the two of them (0038).
class BuddyScreen extends ConsumerStatefulWidget {
  const BuddyScreen({super.key});
  @override
  ConsumerState<BuddyScreen> createState() => _BuddyScreenState();
}

class _BuddyScreenState extends ConsumerState<BuddyScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() f) async {
    if (_busy) return;
    setState(() => _busy = true);
    await trySave(context, f);
    ref.invalidate(buddiesProvider);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _ask() => _run(() async {
        final matched = await ref.read(repositoryProvider).requestBuddy();
        if (!mounted) return;
        showSnack(context, matched ? 'Matched! Say hello to your buddy.' : 'You are in the queue. We tell you as soon as a mentor is free.');
      });

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider).valueOrNull;
    final buddies = ref.watch(buddiesProvider);
    final small = Theme.of(context).textTheme.bodySmall;

    return Scaffold(
      appBar: AppBar(title: const Text('First-year buddy')),
      body: RefreshIndicator(
        onRefresh: () => pullRefresh(ref, [buddiesProvider.future]),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          GradientCard(
            gradient: Brand.goldGradient,
            padding: const EdgeInsets.all(20),
            child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.handshake_rounded, color: Colors.white, size: 32),
              SizedBox(height: 10),
              Text('Nobody should figure out university alone.',
                  style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
              SizedBox(height: 6),
              Text('Get matched with a senior student and talk in a private chat. Ask anything: fees, lecturers, where to eat.',
                  style: TextStyle(color: Colors.white, height: 1.4)),
            ]),
          ),
          const SizedBox(height: 16),
          AsyncBody(
            value: buddies,
            onRetry: () => ref.invalidate(buddiesProvider),
            builder: (list) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final b in list) _BuddyCard(b),
              if (!list.any((b) => !b.iAmMentor))
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(user?.isFirstYear == true ? 'You are a first-year: get matched now' : 'Would a buddy help you?',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      const SizedBox(height: 6),
                      const Text('We pick the mentor with the fewest students, from your programme when possible, so they have time for you.'),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: _busy ? null : _ask,
                        icon: const Icon(Icons.favorite_rounded),
                        label: Text(_busy ? 'Matching…' : 'Match me with a buddy'),
                      ),
                    ]),
                  ),
                ),
              if (user != null && !user.isFirstYear)
                Card(
                  child: SwitchListTile(
                    secondary: const Icon(Icons.volunteer_activism_rounded),
                    title: const Text('I can mentor new students'),
                    subtitle: Text('5 students at most. Turn it off to stop getting new ones.', style: small),
                    value: user.isBuddyMentor,
                    onChanged: _busy ? null : (v) => _run(() => ref.read(repositoryProvider).updateProfile(user.copyWith(isBuddyMentor: v))),
                  ),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _BuddyCard extends StatelessWidget {
  const _BuddyCard(this.b);
  final BuddyPair b;

  @override
  Widget build(BuildContext context) {
    if (!b.isMatched) {
      return const Card(
        child: ListTile(
          leading: Icon(Icons.hourglass_top_rounded, color: Brand.amber),
          title: Text('You are in the queue', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('Every mentor is busy right now. You get an alert as soon as one is free.'),
        ),
      );
    }
    final name = (b.otherName ?? '').trim().isEmpty ? 'Your buddy' : b.otherName!.trim();
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: CircleAvatar(
          backgroundColor: Brand.amber.withValues(alpha: 0.2),
          child: Text(name[0].toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w800, color: Brand.amber)),
        ),
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text([
          b.iAmMentor ? 'You mentor them' : 'Your mentor',
          if ((b.otherProgramme ?? '').isNotEmpty) b.otherProgramme!,
          if (b.otherYear != null) 'Year ${b.otherYear}',
        ].join(' · ')),
        trailing: b.chatId == null
            ? null
            : FilledButton.tonalIcon(
                onPressed: () => context.push('/groups/${b.chatId}'),
                icon: const Icon(Icons.forum_rounded, size: 18),
                label: const Text('Chat'),
              ),
      ),
    );
  }
}
