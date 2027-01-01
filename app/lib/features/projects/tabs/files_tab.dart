import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/data.dart';
import '../../../core/files.dart';
import '../../../core/format.dart';
import '../../../core/models.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/file_drop_zone.dart';
import '../project_detail_screen.dart';

/// All project attachments grouped by category (LPO, drawings, photos, certificate…).
class FilesTab extends ConsumerWidget {
  const FilesTab({super.key, required this.project});
  final Project project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider);
    final async = ref.watch(attachmentsProvider(project.id));
    final uploadable = AttachmentCategory.uploadableBy(user.role, onProject: project.isOn(user.id));

    void refresh(AttachmentCategory cat) {
      ref.invalidate(attachmentsProvider(project.id));
      if (cat == AttachmentCategory.completionCertificate) refreshProject(ref, project.id);
    }

    Future<void> upload(AttachmentCategory cat) async {
      if (await pickAndUpload(context, ref, projectId: project.id, category: cat) && context.mounted) refresh(cat);
    }

    Future<void> drop(AttachmentCategory cat, List<PendingFile> files) async {
      if (await uploadFiles(context, ref, files, projectId: project.id, category: cat) && context.mounted) refresh(cat);
    }

    // Files dropped anywhere else on the tab: ask what they are first.
    Future<void> dropAnywhere(List<PendingFile> files) async {
      final cat = uploadable.length == 1 ? uploadable.single : await _askCategory(context, files, uploadable);
      if (cat != null && context.mounted) await drop(cat, files);
    }

    return FileDropZone(
      enabled: uploadable.isNotEmpty,
      label: 'Drop to upload to this project',
      onFiles: dropAnywhere,
      child: PageBody(
        onRefresh: () async => ref.invalidate(attachmentsProvider(project.id)),
        children: [
          if (uploadable.isNotEmpty)
            SectionCard(
              title: 'Upload',
              subtitle: supportsFileDrop ? 'Drag files onto a type below, or anywhere on this page. You can also click a type to choose files.' : null,
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final c in uploadable)
                  FileDropZone(
                    radius: S.radiusSm,
                    onFiles: (files) => drop(c, files),
                    child: OutlinedButton.icon(onPressed: () => upload(c), icon: const Icon(LucideIcons.fileUp, size: 16), label: Text(c.label)),
                  ),
              ]),
            ),
          async.when(
            loading: () => const LoadingView(),
            error: (e, _) => ErrorView(e, onRetry: () => ref.invalidate(attachmentsProvider(project.id))),
            data: (files) {
              if (files.isEmpty) return const SectionCard(child: EmptyState('No files yet', icon: LucideIcons.folderOpen));
              final groups = <AttachmentCategory, List<Attachment>>{};
              for (final f in files) {
                groups.putIfAbsent(f.category, () => []).add(f);
              }
              return Column(children: [
                for (final cat in AttachmentCategory.values)
                  if (groups[cat] != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: FileDropZone(
                        enabled: uploadable.contains(cat),
                        label: 'Drop to add to ${cat.label}',
                        onFiles: (files) => drop(cat, files),
                        child: SectionCard(
                          title: '${cat.label} (${groups[cat]!.length})',
                          child: Column(children: [
                            for (final f in groups[cat]!)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(f.isImage ? LucideIcons.image : f.mimeType == 'application/pdf' ? LucideIcons.fileText : LucideIcons.fileText),
                                title: Text(f.fileName, overflow: TextOverflow.ellipsis),
                                subtitle: Text('${fmtSize(f.size)} · ${fmtDateTime(f.createdAt)}${f.uploadedByName == null ? '' : ' · ${f.uploadedByName}'}'),
                                onTap: () => openAttachment(context, ref, f),
                                trailing: (user.role.canManageProjects || f.uploadedById == user.id)
                                    ? IconButton(
                                        tooltip: 'Delete',
                                        icon: const Icon(LucideIcons.trash2, size: 18),
                                        onPressed: () async {
                                          if (await confirm(context, 'Delete file', 'Delete ${f.fileName}?', destructive: true, confirmLabel: 'Delete') && context.mounted) {
                                            await runAction(context, () async {
                                              await ref.read(apiProvider).delete('/attachments/${f.id}');
                                              ref.invalidate(attachmentsProvider(project.id));
                                              refreshProject(ref, project.id);
                                            });
                                          }
                                        },
                                      )
                                    : null,
                              ),
                          ]),
                        ),
                      ),
                    ),
              ]);
            },
          ),
        ],
      ),
    );
  }
}

Future<AttachmentCategory?> _askCategory(BuildContext context, List<PendingFile> files, List<AttachmentCategory> options) => showDialog<AttachmentCategory>(
      context: context,
      builder: (c) => AppDialog(
        maxWidth: 520,
        title: Text(files.length == 1 ? 'What is this file?' : 'What are these ${files.length} files?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            [...files.take(5).map((f) => f.name), if (files.length > 5) 'and ${files.length - 5} more'].join('\n'),
            style: c.tt.bodyMedium?.copyWith(color: c.pal.muted),
          ),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final o in options) OutlinedButton(onPressed: () => Navigator.pop(c, o), child: Text(o.label)),
          ]),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel'))],
      ),
    );
