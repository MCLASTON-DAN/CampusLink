import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../core/theme.dart';
import '../core/config.dart';
import '../data/community_repository.dart' show CommunityException;

/// A card painted with a brand gradient. Used for hero tiles and feature entry points.
class GradientCard extends StatelessWidget {
  const GradientCard({
    super.key,
    required this.gradient,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(18),
    this.radius = 22,
  });

  final Gradient gradient;
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          gradient: gradient,
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: (gradient.colors.last).withValues(alpha: 0.28),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Feature tile: icon + title + subtitle on a gradient.
class FeatureTile extends StatelessWidget {
  const FeatureTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.gradient,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Gradient gradient;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GradientCard(
      gradient: gradient,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: Colors.white, size: 24),
          ),
          const SizedBox(height: 14),
          Text(title,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 4),
          Text(subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 12.5)),
        ],
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ),
          if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ),
    );
  }
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.label, {super.key, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 12)),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.subtitle, this.action});
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(gradient: Brand.primaryGradient, shape: BoxShape.circle),
              child: Icon(icon, color: Colors.white, size: 32),
            ),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(subtitle!, textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant)),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

/// What went wrong, in words a student can act on. Never the raw error.
String friendlyError(Object e) {
  final t = '$e'.toLowerCase();
  for (final w in const ['socket', 'failed host', 'clientexception', 'timeout', 'network', 'connection', 'xmlhttprequest', 'failed to fetch']) {
    if (t.contains(w)) return 'No internet connection. Check your data or Wi-Fi and try again.';
  }
  if (e is CommunityException) return e.message;
  if (e is PostgrestException) {
    if (e.code == '42501' && !e.message.contains(' not ')) return 'You do not have permission to do that.';
    if (e.code == 'P0001' || e.code == '42501') return e.message; // our own rules, already in plain words
  } else if (e is Exception && '$e'.startsWith('Exception: ')) {
    return '$e'.substring(11);
  }
  return 'Something went wrong on our side. Please try again in a moment.';
}

/// "Could not load", why, and a button to try again.
class LoadFailed extends StatelessWidget {
  const LoadFailed(this.error, {super.key, this.onRetry});
  final Object error;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => EmptyState(
        icon: Icons.wifi_off_rounded,
        title: 'Could not load',
        subtitle: friendlyError(error),
        action: onRetry == null ? null : FilledButton(onPressed: onRetry, child: const Text('Try again')),
      );
}

/// Runs a save and always tells the person how it went. True when it worked.
Future<bool> trySave(BuildContext context, Future<void> Function() save, {String? done}) async {
  try {
    await save();
    if (done != null && context.mounted) showSnack(context, done);
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, friendlyError(e));
    return false;
  }
}

/// Last row of a long list: loads the next page by itself when it comes into
/// view. After a failure it waits for a tap instead of trying forever.
class LoadMoreRow extends StatefulWidget {
  const LoadMoreRow({super.key, required this.busy, required this.failed, required this.onLoad});
  final bool busy, failed;
  final VoidCallback onLoad;
  @override
  State<LoadMoreRow> createState() => _LoadMoreRowState();
}

class _LoadMoreRowState extends State<LoadMoreRow> {
  void _auto() {
    if (widget.busy || widget.failed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.busy && !widget.failed) widget.onLoad();
    });
  }

  @override
  void initState() {
    super.initState();
    _auto();
  }

  @override
  void didUpdateWidget(LoadMoreRow old) {
    super.didUpdateWidget(old);
    if (old.busy && !widget.busy) _auto(); // still in view after a page: get the next
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: widget.failed
              ? OutlinedButton(onPressed: widget.onLoad, child: const Text('Could not load more. Try again'))
              : const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
        ),
      );
}

/// Pull to refresh: the spinner stays until the new data is really here.
Future<void> pullRefresh(WidgetRef ref, List<Refreshable<Future<Object?>>> lists) async {
  try {
    await Future.wait([for (final l in lists) ref.refresh(l)]);
  } catch (_) {/* the screen itself shows what could not load */}
}

/// Wraps an AsyncValue into loading / error / data with a retry button.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({super.key, required this.value, required this.builder, this.onRetry});
  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnRefresh: true,
      data: builder,
      loading: () => const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator())),
      error: (e, _) => LoadFailed(e, onRetry: onRetry),
    );
  }
}

/// When something happened, like Instagram/Facebook do it, but never
/// ambiguous: "just now", "5 min ago", "3 h ago", "Yesterday at 14:30",
/// "25 Nov at 14:30" (this year), "25 Nov 2025" (older). A bare weekday
/// ("Tue") is never used, because it doesn't say which Tuesday.
/// Times are always shown in the phone's own time zone (Kampala for most).
String friendlyDate(DateTime d, {DateTime? now}) {
  final t = d.toLocal();
  final n = (now ?? DateTime.now()).toLocal();
  final diff = n.difference(t);
  if (diff.isNegative) return scheduledDate(t, now: n); // in the future (scheduled)
  if (diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(t.year, t.month, t.day);
  if (day == today) return '${diff.inHours} h ago';
  if (day == today.subtract(const Duration(days: 1))) return 'Yesterday at ${DateFormat('HH:mm').format(t)}';
  if (t.year == n.year) return DateFormat("d MMM 'at' HH:mm").format(t);
  return DateFormat('d MMM yyyy').format(t);
}

/// For things that will happen: "Today, 14:00", "Tomorrow, 09:00",
/// "Sat 29 Nov, 10:00", with the year when it's not this year.
String scheduledDate(DateTime d, {DateTime? now}) {
  final t = d.toLocal();
  final n = (now ?? DateTime.now()).toLocal();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(t.year, t.month, t.day);
  final time = DateFormat('HH:mm').format(t);
  if (day == today) return 'Today, $time';
  if (day == today.add(const Duration(days: 1))) return 'Tomorrow, $time';
  if (day == today.subtract(const Duration(days: 1))) return 'Yesterday, $time';
  return t.year == n.year ? DateFormat('EEE d MMM, HH:mm').format(t) : DateFormat('EEE d MMM yyyy, HH:mm').format(t);
}

/// The whole date, for tooltips: "Tuesday 25 November 2026 at 14:30".
String fullDate(DateTime d) => DateFormat("EEEE d MMMM yyyy 'at' HH:mm").format(d.toLocal());

/// Events: day, date and time, never just a weekday.
String eventDate(DateTime d) {
  final t = d.toLocal();
  final n = DateTime.now();
  final diff = DateTime(t.year, t.month, t.day).difference(DateTime(n.year, n.month, n.day)).inDays;
  final time = DateFormat('HH:mm').format(t);
  if (diff == 0) return 'Today · $time';
  if (diff == 1) return 'Tomorrow · $time';
  return t.year == n.year ? DateFormat('EEE d MMM · HH:mm').format(t) : DateFormat('EEE d MMM yyyy · HH:mm').format(t);
}

/// A timestamp that stays correct ("5 min ago" becomes "6 min ago") and shows
/// the full date when touched or hovered.
class TimeStamp extends StatefulWidget {
  const TimeStamp(this.at, {super.key, this.prefix = '', this.suffix = '', this.style});
  final DateTime at;
  final String prefix;
  final String suffix;
  final TextStyle? style;
  @override
  State<TimeStamp> createState() => _TimeStampState();
}

class _TimeStampState extends State<TimeStamp> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Only fresh items change wording minute by minute.
    if (DateTime.now().difference(widget.at.toLocal()).inHours < 24) {
      _tick = Timer.periodic(const Duration(minutes: 1), (_) => mounted ? setState(() {}) : null);
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
        message: fullDate(widget.at),
        triggerMode: TooltipTriggerMode.tap,
        child: Text('${widget.prefix}${friendlyDate(widget.at)}${widget.suffix}',
            style: widget.style ?? Theme.of(context).textTheme.bodySmall),
      );
}

const dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

Color categoryColor(String c) => switch (c) {
      'finance' => Brand.amber,
      'academic' => Brand.indigo,
      'events' => Brand.violet,
      'welfare' || 'health' => Brand.coral,
      'it' => const Color(0xFF0EA5E9),
      'library' => Brand.teal,
      _ => const Color(0xFF64748B),
    };

IconData categoryIcon(String c) => switch (c) {
      'finance' => Icons.payments_rounded,
      'academic' => Icons.school_rounded,
      'events' => Icons.celebration_rounded,
      'welfare' => Icons.volunteer_activism_rounded,
      'health' => Icons.favorite_rounded,
      'it' => Icons.computer_rounded,
      'library' => Icons.local_library_rounded,
      'admin' => Icons.badge_rounded,
      _ => Icons.campaign_rounded,
    };

void showSnack(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
}



/// "Privacy policy · Terms of use", opened in the browser.
class LegalLinks extends StatelessWidget {
  const LegalLinks({super.key});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    Widget link(String label, String url) => TextButton(
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact, textStyle: style),
          onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
          child: Text(label),
        );
    return Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
      link('Privacy policy', AppConfig.privacyUrl),
      Text('·', style: style),
      link('Terms of use', AppConfig.termsUrl),
    ]);
  }
}
