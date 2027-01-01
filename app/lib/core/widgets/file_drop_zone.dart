import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/rendering.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../files.dart';
import '../theme.dart';

/// Dragging files from the file manager only exists on desktop.
final supportsFileDrop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

/// Lets people drop files from Explorer onto [child]. Zones can be nested: the innermost one
/// under the pointer wins, and a zone covered by a dialog ignores the drop.
///
/// [onFiles] receives the dropped files unchecked; [uploadFiles] reports unsupported or oversized ones.
class FileDropZone extends StatefulWidget {
  const FileDropZone({super.key, required this.onFiles, required this.child, this.enabled = true, this.label, this.radius = S.radius});
  final Future<void> Function(List<PendingFile> files) onFiles;
  final Widget child;
  final bool enabled;

  /// Shown over the child while files hover over it. Leave out for small targets such as buttons.
  final String? label;
  final double radius;

  @override
  State<FileDropZone> createState() => _FileDropZoneState();
}

class _FileDropZoneState extends State<FileDropZone> {
  bool _hover = false;

  /// desktop_drop only compares bounds, so check what is really under the pointer.
  bool _isTarget(Offset global) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, global, View.of(context).viewId);
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData && target.metaData is _FileDropZoneState) return target.metaData == this;
    }
    return false;
  }

  void _setHover(bool v) {
    if (mounted && v != _hover) setState(() => _hover = v);
  }

  Future<void> _drop(DropDoneDetails d) async {
    final accept = d.files.isNotEmpty && _isTarget(d.globalPosition);
    _setHover(false);
    if (!accept) return;
    final files = [for (final f in d.files) await pendingFromPath(f.path)];
    if (mounted) await widget.onFiles(files);
  }

  @override
  Widget build(BuildContext context) {
    if (!supportsFileDrop) return widget.child;
    final p = context.pal;
    return DropTarget(
      enable: widget.enabled,
      onDragEntered: (d) => _setHover(_isTarget(d.globalPosition)),
      onDragUpdated: (d) => _setHover(_isTarget(d.globalPosition)),
      onDragExited: (_) => _setHover(false),
      onDragDone: _drop,
      child: MetaData(
        metaData: widget.enabled ? this : null,
        behavior: HitTestBehavior.translucent,
        child: Stack(children: [
          widget.child,
          if (_hover && widget.enabled)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.brand.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(widget.radius),
                    border: Border.all(color: p.brand, width: 2),
                  ),
                  child: widget.label == null
                      ? null
                      : Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(color: p.brand, borderRadius: BorderRadius.circular(S.radiusSm)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(LucideIcons.fileUp, size: 16, color: Colors.white),
                            const SizedBox(width: 8),
                            Flexible(child: Text(widget.label!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
                          ]),
                        ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
