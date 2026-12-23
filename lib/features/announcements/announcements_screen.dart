import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../widgets/common.dart';
import '../../widgets/confirm_send.dart';
import '../../widgets/section.dart';
import '../attachments/attachments.dart';
import '../community/social.dart';

/// "Seen by" numbers for a set of announcements (only authors and staff get rows back).
final _seenProvider = FutureProvider.autoDispose.family<Map<String, (int, DateTime?)>, String>(
    (ref, key) => SocialApi.instance.seenCounts(key.split(',')));

/// Announcements already marked as seen in this session, so we tell the server once.
final _recorded = <String>{};

class AnnouncementsScreen extends ConsumerStatefulWidget {
  const AnnouncementsScreen({super.key});

  @override
  ConsumerState<AnnouncementsScreen> createState() => _AnnouncementsScreenState();
}

class _AnnouncementsScreenState extends ConsumerState<AnnouncementsScreen> {
  static const _pageSize = 30;
  static const _filters = ['for me', 'all', 'academic', 'finance', 'events', 'welfare', 'general'];
  String _filter = _filters.first;

  final _older = <Announcement>[]; // pages after the first
  bool _loadingMore = false, _end = false, _moreFailed = false;

  /// Cards really shown on this screen, sent together a moment later.
  final _justSeen = <String>{};
  Timer? _seenTimer;

  @override
  void dispose() {
    _seenTimer?.cancel();
    super.dispose();
  }

  /// "Seen by" must be true: only a card that was drawn counts, not the whole
  /// list the moment the page opens.
  void _seen(Announcement a) {
    if (!SocialApi.instance.live || !_recorded.add(a.id)) return;
    _justSeen.add(a.id);
    _seenTimer ??= Timer(const Duration(seconds: 1), () {
      _seenTimer = null;
      final ids = _justSeen.toList();
      _justSeen.clear();
      SocialApi.instance.recordAnnouncementViews(ids).catchError((_) => _recorded.removeAll(ids));
    });
  }

  void _restart() {
    _older.clear();
    _end = false;
    _moreFailed = false;
  }

  Future<void> _loadMore(List<Announcement> first) async {
    if (_loadingMore || _end) return;
    final all = [...first, ..._older].where((a) => !a.isPinned);
    setState(() => (_loadingMore = true, _moreFailed = false));
    try {
      final page = await ref
          .read(repositoryProvider)
          .announcements(limit: _pageSize, before: all.isEmpty ? DateTime.now() : all.last.createdAt);
      if (mounted) {
        setState(() {
          _older.addAll(page);
          _end = page.length < _pageSize;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _moreFailed = true);
    }
    if (mounted) setState(() => _loadingMore = false);
  }

  bool _show(Announcement a, Profile? me) => switch (_filter) {
        'all' => true,
        'for me' => a.isFor(me),
        _ => a.category == _filter,
      };

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider).valueOrNull;
    final data = ref.watch(announcementsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Announcements')),
      floatingActionButton: user?.canAnnounce == true
          ? FloatingActionButton.extended(
              onPressed: _compose,
              icon: const Icon(Icons.edit_rounded),
              label: const Text('Post'),
            )
          : null,
      body: Column(
        children: [
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _filters.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final c = _filters[i];
                return ChoiceChip(
                  label: Text(c[0].toUpperCase() + c.substring(1)),
                  selected: c == _filter,
                  onSelected: (_) => setState(() => _filter = c),
                );
              },
            ),
          ),
          Expanded(
            child: AsyncBody(
              value: data,
              onRetry: () => ref.invalidate(announcementsProvider),
              builder: (first) {
                final all = [...first, ..._older];
                final shown = all.where((a) => _show(a, user)).toList();
                final canMore = !_end && first.length >= _pageSize;
                final ids = [for (final a in all) a.id];
                // One question for files and one for "seen by", 30 notices at a time.
                final files = <String, List<Attachment>>{};
                final seen = <String, (int, DateTime?)>{};
                for (var i = 0; i < ids.length; i += _pageSize) {
                  final part = ids.sublist(i, (i + _pageSize).clamp(0, ids.length));
                  files.addAll(ref.watch(attachmentsProvider(AttachmentQuery('announcement', part))).valueOrNull ?? const {});
                  if (user?.canAnnounce == true && SocialApi.instance.live) {
                    seen.addAll(ref.watch(_seenProvider(part.join(','))).valueOrNull ?? const {});
                  }
                }
                return RefreshIndicator(
                  onRefresh: () async {
                    setState(_restart);
                    ref.invalidate(_seenProvider);
                    ref.invalidate(attachmentsProvider);
                    await pullRefresh(ref, [announcementsProvider.future]);
                  },
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                    itemCount: shown.length + 1,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      if (i == shown.length) {
                        if (canMore) {
                          return LoadMoreRow(busy: _loadingMore, failed: _moreFailed, onLoad: () => _loadMore(first));
                        }
                        return shown.isEmpty
                            ? const EmptyState(icon: Icons.campaign_rounded, title: 'Nothing here yet')
                            : const SizedBox.shrink();
                      }
                      final a = shown[i];
                      _seen(a);
                      return _AnnouncementCard(
                        a,
                        key: ValueKey(a.id),
                        seen: seen[a.id],
                        files: files[a.id] ?? const [],
                        canEditFiles: user != null && !a.isRetracted && (user.isSuperAdmin || user.id == a.authorId),
                        onFilesChanged: () => ref.invalidate(attachmentsProvider),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _compose() async {
    final posted = await Navigator.of(context, rootNavigator: true)
        .push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const ComposeAnnouncementScreen()));
    if (posted != true || !mounted) return;
    setState(_restart);
    ref.invalidate(announcementsProvider);
    ref.invalidate(attachmentsProvider);
  }
}

/// Writing an announcement: a full page, so a stray tap outside can't throw the
/// text away, and nothing is cleared until the server has really saved it.
class ComposeAnnouncementScreen extends ConsumerStatefulWidget {
  const ComposeAnnouncementScreen({super.key});
  @override
  ConsumerState<ComposeAnnouncementScreen> createState() => _ComposeAnnouncementState();
}

class _ComposeAnnouncementState extends ConsumerState<ComposeAnnouncementScreen> {
  static const _audiences = {
    'all': 'Everyone',
    'year:1': 'Year 1',
    'year:2': 'Year 2',
    'year:3': 'Year 3',
    'year:4': 'Year 4',
    'year:5': 'Year 5',
  };

  /// Chosen once: a second try after a failure can never post it twice.
  final _id = const Uuid().v4();
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController(), _body = TextEditingController();
  String _category = 'general', _audience = 'all';
  bool _pinned = false, _busy = false;
  var _files = <PickedFile>[];

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    if (_busy || !_form.currentState!.validate()) return;
    final title = _title.text.trim(), body = _body.text.trim();
    final sure = await confirmBeforeSending(context,
        title: title,
        preview: [
          body,
          if (_files.isNotEmpty) '📎 ${_files.length} file${_files.length == 1 ? '' : 's'}: ${_files.map((f) => f.name).join(', ')}',
        ].join('\n\n'),
        reach: _audience == 'all'
            ? 'Everyone on CampusLink gets an alert.'
            : '${_audiences[_audience]} students get an alert, and anyone who has not filled in their year.',
        sendLabel: 'Post');
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    final ok = await trySave(
      context,
      () => ref.read(repositoryProvider).postAnnouncement(Announcement(
            id: _id,
            title: title,
            body: body,
            category: _category,
            audience: _audience,
            isPinned: _pinned,
            createdAt: DateTime.now(),
          )),
      done: _files.isEmpty ? 'Announcement posted' : 'Posted. Uploading files…',
    );
    if (!mounted) return;
    if (!ok) return setState(() => _busy = false);
    await uploadAfterPosting(context, 'announcement', _id, _files);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy && _title.text.isEmpty && _body.text.isEmpty,
        onPopInvokedWithResult: (gone, _) async {
          if (gone || _busy) return;
          final leave = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Throw this away?'),
              content: const Text('It has not been posted.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep writing')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Throw away')),
              ],
            ),
          );
          if (leave == true && context.mounted) Navigator.pop(context, false);
        },
        child: Scaffold(
          appBar: AppBar(title: const Text('New announcement')),
          body: Form(
            key: _form,
            child: PageBody(maxWidth: 640, children: [
              TextFormField(
                controller: _title,
                maxLength: 120,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Title'),
                validator: (v) => (v ?? '').trim().length < 5 ? 'Write a clear title (5 letters or more).' : null,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _body,
                minLines: 5,
                maxLines: 14,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Message', alignLabelWithHint: true),
                validator: (v) => (v ?? '').trim().length < 10 ? 'Say what people need to know (10 letters or more).' : null,
              ),
              const SizedBox(height: 8),
              AttachmentPicker(files: _files, onChanged: (v) => setState(() => _files = v)),
              const SizedBox(height: 20),
              DropdownButtonFormField<String>(
                initialValue: _audience,
                decoration: const InputDecoration(labelText: 'Who is it for?'),
                items: [for (final e in _audiences.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => setState(() => _audience = v ?? 'all'),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  for (final c in ['general', 'academic', 'finance', 'events', 'welfare'])
                    DropdownMenuItem(value: c, child: Text(c[0].toUpperCase() + c.substring(1)))
                ],
                onChanged: (v) => setState(() => _category = v ?? 'general'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Pin to top'),
                subtitle: const Text('Keep it above newer ones. Use it rarely.'),
                value: _pinned,
                onChanged: (v) => setState(() => _pinned = v),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _post,
                icon: const Icon(Icons.campaign_rounded),
                label: Text(_busy ? 'Posting…' : 'Read it once more, then post'),
              ),
            ]),
          ),
        ),
      );
}

class _AnnouncementCard extends StatelessWidget {
  const _AnnouncementCard(this.a, {super.key, this.seen, this.files = const [], this.canEditFiles = false, this.onFilesChanged});
  final Announcement a;
  final (int, DateTime?)? seen;
  final List<Attachment> files;
  final bool canEditFiles;
  final VoidCallback? onFilesChanged;

  @override
  Widget build(BuildContext context) {
    final color = categoryColor(a.category);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                StatusChip(a.category, color: color),
                if (a.audience != 'all') ...[
                  const SizedBox(width: 6),
                  StatusChip(a.audience.replaceAll(':', ' '), color: Brand.violet),
                ],
                const Spacer(),
                if (a.isPinned) const Icon(Icons.push_pin_rounded, size: 16, color: Brand.coral),
                const SizedBox(width: 6),
                TimeStamp(a.createdAt),
              ],
            ),
            if (a.isRetracted) RetractedBanner(word: 'Retracted', reason: a.retractReason),
            const SizedBox(height: 10),
            Text(a.title,
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, decoration: a.isRetracted ? TextDecoration.lineThrough : null)),
            const SizedBox(height: 6),
            Opacity(
              opacity: a.isRetracted ? 0.55 : 1,
              child: Text(a.body, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.4)),
            ),
            AttachmentList(files: files, canRemove: canEditFiles, onChanged: onFilesChanged),
            if (canEditFiles && files.length < AttachmentsApi.maxFiles && AttachmentsApi.instance.available)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.attach_file_rounded, size: 18),
                  label: Text(files.isEmpty ? 'Add files' : 'Add more files'),
                  onPressed: () async {
                    final (more, note) = await AttachmentsApi.instance.pick(already: files.length);
                    if (note != null && context.mounted) showSnack(context, note);
                    if (more.isEmpty || !context.mounted) return;
                    await uploadAfterPosting(context, 'announcement', a.id, more);
                    onFilesChanged?.call();
                  },
                ),
              ),
            EditedMark(a.editedAt),
            if (seen != null) _SeenRow(a, seen!),
            if (!a.isRetracted) _RetractButton(a),
          ],
        ),
      ),
    );
  }
}

/// "Seen by N" for staff, plus a one-time nudge to everyone who has not opened it yet.
class _SeenRow extends ConsumerStatefulWidget {
  const _SeenRow(this.a, this.seen);
  final Announcement a;
  final (int, DateTime?) seen;
  @override
  ConsumerState<_SeenRow> createState() => _SeenRowState();
}

class _SeenRowState extends ConsumerState<_SeenRow> {
  bool _busy = false;
  DateTime? _sentAt;

  Future<void> _remind() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remind people?'),
        content: const Text('Everyone it was meant for who has not opened it gets one alert. You can only do this once per announcement.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send reminder')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final n = await SocialApi.instance.remindAnnouncement(widget.a.id);
      if (!mounted) return;
      setState(() => _sentAt = DateTime.now());
      showSnack(context, n == 0 ? 'Everyone has already seen it.' : 'Reminder sent to $n ${n == 1 ? 'person' : 'people'}.');
    } catch (e) {
      if (mounted) showSnack(context, '$e'.contains('already') ? 'A reminder was already sent.' : 'Could not send the reminder.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(currentUserProvider).valueOrNull;
    final (n, remindedAt) = widget.seen;
    final when = _sentAt ?? remindedAt;
    final canRemind = !widget.a.isRetracted && me != null && (me.isSuperAdmin || me.id == widget.a.authorId);
    final style = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(children: [
        const Icon(Icons.visibility_outlined, size: 16),
        const SizedBox(width: 4),
        Text('Seen by $n', style: style),
        const Spacer(),
        if (when != null)
          Text('Reminded ${friendlyDate(when)}', style: style)
        else if (canRemind)
          TextButton.icon(
            onPressed: _busy ? null : _remind,
            icon: const Icon(Icons.notifications_active_outlined, size: 18),
            label: const Text('Remind the rest'),
          ),
      ]),
    );
  }
}

/// The author or the super admin can retract a wrong announcement (with a public reason).
class _RetractButton extends ConsumerWidget {
  const _RetractButton(this.a);
  final Announcement a;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(currentUserProvider).valueOrNull;
    if (me == null || !(me.isSuperAdmin || me.id == a.authorId)) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerRight,
      child: TextButton.icon(
        icon: const Icon(Icons.report_rounded, size: 18),
        label: const Text('Retract'),
        onPressed: () async {
          final why = await askReason(context, title: 'Retract this announcement?', hint: 'e.g. The deadline is 5 Dec, not 3 Dec.');
          if (why == null) return;
          try {
            await ref.read(repositoryProvider).retractAnnouncement(a.id, why);
            ref.invalidate(announcementsProvider);
          } catch (e) {
            if (context.mounted) showSnack(context, friendlyError(e));
          }
        },
      ),
    );
  }
}
