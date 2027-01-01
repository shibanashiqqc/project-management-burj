import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import 'api_client.dart';
import 'models.dart';
import 'providers.dart';
import 'widgets/common.dart';

const _mimeByExt = {
  'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp', 'heic': 'image/heic', 'heif': 'image/heif',
  'pdf': 'application/pdf',
  'doc': 'application/msword', 'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel', 'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'dwg': 'image/vnd.dwg', 'dxf': 'application/dxf',
};

String mimeFor(String fileName) {
  final ext = fileName.contains('.') ? fileName.split('.').last.toLowerCase() : '';
  return _mimeByExt[ext] ?? 'application/octet-stream';
}

const maxUploadBytes = 25 * 1024 * 1024;

/// A file the user picked or dropped that has not been uploaded yet.
/// [problem] is set when it cannot be uploaded (a folder, unsupported type, too large).
class PendingFile {
  PendingFile({required this.name, required int size, required this.read, String? problem}) : problem = problem ?? _check(name, size);
  final String name;
  final Future<Uint8List> Function() read;
  final String? problem;

  static String? _check(String name, int size) {
    if (!_mimeByExt.containsKey(name.contains('.') ? name.split('.').last.toLowerCase() : '')) return '$name: this file type is not supported';
    if (size > maxUploadBytes) return '$name is larger than 25 MB';
    return null;
  }
}

/// Describes a file dropped from the file manager. Its content is only read when uploading.
Future<PendingFile> pendingFromPath(String path) async {
  final name = path.split(Platform.pathSeparator).last;
  final file = File(path);
  final stat = await file.stat();
  final problem = switch (stat.type) {
    FileSystemEntityType.file => null,
    FileSystemEntityType.directory => '$name is a folder. Drop the files inside it instead',
    _ => '$name could not be read',
  };
  return PendingFile(name: name, size: stat.size, read: file.readAsBytes, problem: problem);
}

enum _Source { camera, gallery, files }

/// Lets the user pick files, or take a photo on phones. Empty when cancelled.
Future<List<PendingFile>> pickFiles(BuildContext context) async {
  final isPhone = Platform.isAndroid || Platform.isIOS;
  _Source? source = _Source.files;
  if (isPhone) {
    source = await showAppSheet<_Source>(
      context,
      title: 'Add attachment',
      subtitle: 'Photos and documents up to 25 MB each',
      builder: (c) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetOption(icon: LucideIcons.camera, title: 'Take photo', description: 'Use the camera', onTap: () => Navigator.pop(c, _Source.camera)),
          SheetOption(icon: LucideIcons.images, title: 'Choose photos', description: 'Pick one or more from the gallery', onTap: () => Navigator.pop(c, _Source.gallery)),
          SheetOption(icon: LucideIcons.paperclip, title: 'Choose file', description: 'PDF, Excel, Word or images', onTap: () => Navigator.pop(c, _Source.files)),
        ],
      ),
    );
  }
  if (source == null) return const [];

  final files = <PendingFile>[];
  if (source == _Source.camera) {
    final x = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 80, maxWidth: 2400);
    if (x != null) files.add(PendingFile(name: x.name, size: await x.length(), read: x.readAsBytes));
  } else if (source == _Source.gallery) {
    for (final x in await ImagePicker().pickMultiImage(imageQuality: 80, maxWidth: 2400)) {
      files.add(PendingFile(name: x.name, size: await x.length(), read: x.readAsBytes));
    }
  } else {
    final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: _mimeByExt.keys.toList());
    for (final f in picked) {
      final bytes = await f.readAsBytes();
      files.add(PendingFile(name: f.name, size: bytes.length, read: () async => bytes));
    }
  }
  return files;
}

/// Lets the user pick a file (or take a photo on phones) and uploads it to the project.
/// Returns true when at least one file was uploaded.
Future<bool> pickAndUpload(
  BuildContext context,
  WidgetRef ref, {
  required String projectId,
  required AttachmentCategory category,
  String? dailyReportId,
  String? purchaseId,
  String? invoiceId,
}) async {
  final files = await pickFiles(context);
  if (!context.mounted) return false;
  return uploadFiles(context, ref, files, projectId: projectId, category: category, dailyReportId: dailyReportId, purchaseId: purchaseId, invoiceId: invoiceId);
}

/// Uploads picked or dropped files to the project. One bad file does not stop the others;
/// what failed is shown to the user. Returns true when at least one file was uploaded.
Future<bool> uploadFiles(
  BuildContext context,
  WidgetRef ref,
  List<PendingFile> files, {
  required String projectId,
  required AttachmentCategory category,
  String? dailyReportId,
  String? purchaseId,
  String? invoiceId,
}) async {
  if (files.isEmpty) return false;
  final api = ref.read(apiProvider);
  // Stays up until the result replaces it; large files on a slow line take a while.
  final messenger = ScaffoldMessenger.of(context);
  final sending = files.where((f) => f.problem == null).length;
  if (sending > 0) {
    messenger
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(minutes: 30),
        width: MediaQuery.sizeOf(context).width > 700 ? 420 : null,
        content: Row(children: [
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Expanded(child: Text(sending == 1 ? 'Uploading file…' : 'Uploading $sending files…')),
        ]),
      ));
  }
  var done = 0;
  final failed = <String>[];
  for (final f in files) {
    if (f.problem != null) {
      failed.add(f.problem!);
      continue;
    }
    try {
      await api.upload('/projects/$projectId/attachments',
          fileName: f.name,
          bytes: await f.read(),
          mimeType: mimeFor(f.name),
          fields: {
            'category': category.api,
            'dailyReportId': ?dailyReportId,
            'purchaseId': ?purchaseId,
            'invoiceId': ?invoiceId,
          });
      done++;
    } on FileSystemException {
      failed.add('${f.name} could not be read');
    } catch (e) {
      failed.add('${f.name}: ${ApiException.from(e).message}');
    }
  }
  // Remove rather than hide: hiding animates, and a fast upload would leave this one queued.
  if (sending > 0) messenger.removeCurrentSnackBar();
  if (context.mounted) {
    final uploaded = done == 1 ? 'File uploaded' : '$done files uploaded';
    if (failed.isEmpty) {
      showSnack(context, uploaded);
    } else {
      final shown = [if (done > 0) uploaded, ...failed.take(4), if (failed.length > 4) 'and ${failed.length - 4} more not uploaded'];
      showSnack(context, shown.join('\n'), error: true);
    }
  }
  return done > 0;
}

/// Downloads an attachment to a temporary folder and opens it with the system viewer.
Future<void> openAttachment(BuildContext context, WidgetRef ref, Attachment a) =>
    openRemoteFile(context, ref, path: '/attachments/${a.id}/download', id: a.id, fileName: a.fileName);

Future<void> openRemoteFile(BuildContext context, WidgetRef ref, {required String path, required String id, required String fileName}) async {
  await runAction(context, () async {
    final bytes = await ref.read(apiProvider).download(path);
    final dir = await getTemporaryDirectory();
    final safe = fileName.replaceAll(RegExp(r'[^\w.\- ]'), '_');
    final file = File('${dir.path}${Platform.pathSeparator}${id.substring(0, 8)}_$safe');
    await file.writeAsBytes(bytes, flush: true);
    final r = await OpenFilex.open(file.path);
    if (r.type != ResultType.done) throw Exception('No app found to open $fileName');
  });
}
