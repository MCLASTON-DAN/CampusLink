import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../core/config.dart';
import '../../data/providers.dart';
import '../../widgets/common.dart';
import '../timetable/exams_screen.dart' show importExams;

/// Files on notices: announcements, office posts and lecturers' course
/// messages (supabase/migrations/0037_attachments.sql).
///
/// Files sit in a private bucket. Opening one asks the database for a link
/// that lasts 10 minutes, and the database only gives it to people who can
/// see the notice itself. Upload order: post the notice, then each file to
/// `<type>/<notice id>/<random>-<name>`, then record it.

/// One file on a notice.
class Attachment {
  const Attachment({
    required this.id,
    required this.ownerType,
    required this.ownerId,
    required this.path,
    required this.fileName,
    this.mime,
    this.sizeBytes,
  });
  final String id, ownerType, ownerId, path, fileName;
  final String? mime;
  final int? sizeBytes;

  factory Attachment.fromMap(Map<String, dynamic> m) => Attachment(
        id: m['id'],
        ownerType: m['owner_type'],
        ownerId: m['owner_id'],
        path: m['path'],
        fileName: m['file_name'] ?? 'file',
        mime: m['mime'],
        sizeBytes: (m['size_bytes'] as num?)?.toInt(),
      );

  String get extension => fileExtension(fileName);

  /// Excel or CSV: can be an exam timetable.
  bool get isSpreadsheet => const {'xlsx', 'xls', 'csv'}.contains(extension);
}

String fileExtension(String name) => name.contains('.') ? name.split('.').last.toLowerCase() : '';

/// "2.4 MB", "830 KB".
String fileSizeLabel(int? bytes) {
  if (bytes == null) return '';
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(bytes / 1024).ceil()} KB';
}

({IconData icon, Color color}) fileLook(String ext) => switch (ext) {
      'pdf' => (icon: Icons.picture_as_pdf_rounded, color: const Color(0xFFE53935)),
      'doc' || 'docx' => (icon: Icons.description_rounded, color: const Color(0xFF1E5BBF)),
      'xls' || 'xlsx' || 'csv' => (icon: Icons.table_chart_rounded, color: const Color(0xFF14A44D)),
      'ppt' || 'pptx' => (icon: Icons.slideshow_rounded, color: const Color(0xFFE8741E)),
      'jpg' || 'jpeg' || 'png' || 'webp' => (icon: Icons.image_rounded, color: const Color(0xFF7C3AED)),
      _ => (icon: Icons.insert_drive_file_rounded, color: const Color(0xFF64748B)),
    };

/// A file chosen on this phone, not uploaded yet.
class PickedFile {
  const PickedFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

class AttachmentsApi {
  AttachmentsApi._();
  static final instance = AttachmentsApi._();

  static const maxFiles = 5;
  static const maxBytes = 10 * 1024 * 1024;

  /// Same list as the bucket allows; the type sent is chosen from the name.
  static const mimeByExt = {
    'pdf': 'application/pdf',
    'doc': 'application/msword',
    'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt': 'application/vnd.ms-powerpoint',
    'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'csv': 'text/csv',
    'txt': 'text/plain',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
  };

  bool get available => AppConfig.hasSupabase;
  SupabaseClient get _db => Supabase.instance.client;
  StorageFileApi get _bucket => _db.storage.from('attachments');

  /// Opens the phone's file chooser. Returns the files that are allowed and
  /// a message about any that were left out (too big, wrong type, too many).
  Future<(List<PickedFile>, String?)> pick({required int already}) async {
    final res = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: true,
      type: FileType.custom,
      allowedExtensions: mimeByExt.keys.toList(),
    );
    if (res == null) return (const <PickedFile>[], null);
    final ok = <PickedFile>[];
    final skipped = <String>[];
    for (final f in res.files) {
      final b = f.bytes;
      if (b == null || !mimeByExt.containsKey(fileExtension(f.name))) {
        skipped.add('${f.name} (type not allowed)');
      } else if (b.length > maxBytes) {
        skipped.add('${f.name} (over 10 MB)');
      } else if (already + ok.length >= maxFiles) {
        skipped.add('${f.name} (5 files at most)');
      } else {
        ok.add(PickedFile(f.name, b));
      }
    }
    return (ok, skipped.isEmpty ? null : 'Left out: ${skipped.join(', ')}');
  }

  /// Uploads files to a notice that already exists. Returns the names that
  /// failed (empty when all went well).
  Future<List<String>> uploadAll(String ownerType, String ownerId, List<PickedFile> files) async {
    final failed = <String>[];
    for (final f in files) {
      try {
        final ext = fileExtension(f.name);
        final safe = f.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
        final tail = safe.length > 80 ? safe.substring(safe.length - 80) : safe;
        final path = '$ownerType/$ownerId/${const Uuid().v4().substring(0, 8)}-$tail';
        await _bucket.uploadBinary(path, f.bytes, fileOptions: FileOptions(contentType: mimeByExt[ext], upsert: false));
        await _db.rpc('add_attachment', params: {'p_type': ownerType, 'p_id': ownerId, 'p_path': path, 'p_name': f.name});
      } catch (_) {
        failed.add(f.name);
      }
    }
    return failed;
  }

  /// Files of many notices at once: notice id -> its files.
  Future<Map<String, List<Attachment>>> forOwners(String ownerType, List<String> ids) async {
    if (!available || ids.isEmpty) return const {};
    final rows = await _db.from('attachments').select().eq('owner_type', ownerType).inFilter('owner_id', ids).order('created_at');
    final out = <String, List<Attachment>>{};
    for (final r in rows) {
      final a = Attachment.fromMap(r);
      (out[a.ownerId] ??= []).add(a);
    }
    return out;
  }

  Future<Uint8List> download(Attachment a) => _bucket.download(a.path);

  /// Opens the file in the phone's viewer (PDF reader, Excel, browser).
  Future<void> open(Attachment a) async {
    final url = await _bucket.createSignedUrl(a.path, 600);
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  Future<void> remove(Attachment a) async {
    final path = await _db.rpc('remove_attachment', params: {'p_id': a.id}) as String;
    await _bucket.remove([path]);
  }
}

/// Key for [attachmentsProvider]: one kind of notice and its ids.
class AttachmentQuery {
  const AttachmentQuery(this.ownerType, this.ids);
  final String ownerType;
  final List<String> ids;
  @override
  bool operator ==(Object o) => o is AttachmentQuery && o.ownerType == ownerType && o.ids.join(',') == ids.join(',');
  @override
  int get hashCode => Object.hash(ownerType, ids.join(','));
}

/// Files for a list of notices in one request.
final attachmentsProvider = FutureProvider.autoDispose.family<Map<String, List<Attachment>>, AttachmentQuery>(
    (ref, q) => AttachmentsApi.instance.forOwners(q.ownerType, q.ids));

/// Uploads after posting and tells the author if any file failed.
Future<void> uploadAfterPosting(BuildContext context, String ownerType, String ownerId, List<PickedFile> files) async {
  if (files.isEmpty || !AttachmentsApi.instance.available) return;
  final failed = await AttachmentsApi.instance.uploadAll(ownerType, ownerId, files);
  if (failed.isNotEmpty && context.mounted) {
    showSnack(context, 'Posted, but ${failed.length == 1 ? 'this file' : 'these files'} did not upload: ${failed.join(', ')}. '
        'Open the notice to add ${failed.length == 1 ? 'it' : 'them'} again.');
  }
}

// ------------------------------------------------------------------ widgets

/// "Attach files" for a form, with the chosen files as removable rows.
class AttachmentPicker extends StatelessWidget {
  const AttachmentPicker({super.key, required this.files, required this.onChanged});
  final List<PickedFile> files;
  final ValueChanged<List<PickedFile>> onChanged;

  @override
  Widget build(BuildContext context) {
    if (!AttachmentsApi.instance.available) return const SizedBox.shrink();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      for (final f in files)
        _FileRow(
          name: f.name,
          size: fileSizeLabel(f.bytes.length),
          trailing: IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => onChanged([...files]..remove(f)),
          ),
        ),
      if (files.length < AttachmentsApi.maxFiles)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.attach_file_rounded),
            label: Text(files.isEmpty ? 'Attach files' : 'Attach more'),
            onPressed: () async {
              final (more, note) = await AttachmentsApi.instance.pick(already: files.length);
              if (more.isNotEmpty) onChanged([...files, ...more]);
              if (note != null && context.mounted) showSnack(context, note);
            },
          ),
        ),
      Text('PDF, Word, Excel, PowerPoint or photos · up to 5 files, 10 MB each', style: TextStyle(fontSize: 12, color: muted)),
    ]);
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.name, required this.size, this.trailing, this.onTap});
  final String name, size;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final look = fileLook(fileExtension(name));
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        onTap: onTap,
        leading: Icon(look.icon, color: look.color),
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: size.isEmpty ? null : Text(size),
        trailing: trailing,
      ),
    );
  }
}

/// The files of one notice. Tap to open. Spreadsheets get "Load into Exams"
/// for people who manage exams, so every student sees only their own exams.
class AttachmentList extends ConsumerWidget {
  const AttachmentList({super.key, required this.files, this.canRemove = false, this.onChanged});
  final List<Attachment> files;
  final bool canRemove;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (files.isEmpty) return const SizedBox.shrink();
    final canManageExams = ref.watch(canManageExamsProvider).valueOrNull ?? false;
    final api = AttachmentsApi.instance;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final a in files) ...[
          _FileRow(
            name: a.fileName,
            size: fileSizeLabel(a.sizeBytes),
            onTap: () async {
              try {
                await api.open(a);
              } catch (_) {
                if (context.mounted) showSnack(context, 'Could not open the file. Check your internet and try again.');
              }
            },
            trailing: canRemove
                ? IconButton(
                    tooltip: 'Remove file',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () async {
                      try {
                        await api.remove(a);
                        onChanged?.call();
                      } catch (_) {
                        if (context.mounted) showSnack(context, 'Could not remove the file.');
                      }
                    },
                  )
                : const Icon(Icons.open_in_new_rounded, size: 18),
          ),
          if (a.isSpreadsheet && canManageExams)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.event_available_rounded),
                label: const Text('Load into Exams'),
                onPressed: () async {
                  try {
                    final bytes = await api.download(a);
                    if (context.mounted) await importExams(context, ref, official: true, bytes: bytes, fileName: a.fileName);
                  } catch (_) {
                    if (context.mounted) showSnack(context, 'Could not read the file. Check your internet and try again.');
                  }
                },
              ),
            ),
        ],
      ]),
    );
  }
}
