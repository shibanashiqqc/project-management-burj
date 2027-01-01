import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/data.dart';
import '../../core/files.dart';
import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/file_drop_zone.dart';
import '../../core/widgets/form_fields.dart';

void refreshDocuments(WidgetRef ref) {
  ref.invalidate(validityDocumentsProvider);
  ref.invalidate(vehiclesProvider);
}

/// Saves inside the open dialog, so a server error (such as a plate number that is
/// already used) shows in the form and nothing typed is lost.
mixin _SavesInDialog<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  final form = GlobalKey<FormState>();
  bool saving = false;
  String? error;

  Future<void> save(Future<Object?> Function(ApiClient api) send) async {
    if (!form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final result = await send(ref.read(apiProvider));
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      if (mounted) setState(() => error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  List<Widget> dialogActions(VoidCallback onSave) => [
        OutlinedButton(onPressed: saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: saving ? null : onSave, child: Text(saving ? 'Saving…' : 'Save')),
      ];

  Widget get errorText => Text(error!, style: TextStyle(color: context.pal.danger));
}

// ------------------------------------------------------------------ vehicle

/// Opens the vehicle form. Returns the saved vehicle.
Future<Vehicle?> showVehicleDialog(BuildContext context, WidgetRef ref, [Vehicle? existing]) async {
  final saved = await showDialog<Vehicle>(context: context, builder: (_) => _VehicleDialog(existing));
  if (saved == null || !context.mounted) return null;
  refreshDocuments(ref);
  showSnack(context, 'Vehicle saved');
  return saved;
}

class _VehicleDialog extends ConsumerStatefulWidget {
  const _VehicleDialog(this.existing);
  final Vehicle? existing;
  @override
  ConsumerState<_VehicleDialog> createState() => _VehicleDialogState();
}

class _VehicleDialogState extends ConsumerState<_VehicleDialog> with _SavesInDialog {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _plate = TextEditingController(text: widget.existing?.plateNumber);
  late final _remarks = TextEditingController(text: widget.existing?.remarks);
  late String? _projectId = widget.existing?.projectId;

  @override
  void dispose() {
    _name.dispose();
    _plate.dispose();
    _remarks.dispose();
    super.dispose();
  }

  void _save() => save((api) async {
        final id = widget.existing?.id;
        final body = {'name': _name.text.trim(), 'plateNumber': _plate.text.trim(), 'projectId': _projectId, 'remarks': nullIfEmpty(_remarks.text)};
        return Vehicle(id == null ? await api.post<Json>('/vehicles', body) : await api.patch<Json>('/vehicles/$id', body));
      });

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectsProvider((status: null, search: null, clientId: null))).value ?? const <Project>[];
    // The vehicle's current project may be closed or not visible to this user; keep it selectable.
    final names = {
      if (widget.existing?.projectId != null) widget.existing!.projectId!: widget.existing!.projectName ?? 'Current project',
      for (final p in projects) p.id: '${p.code} · ${p.name}',
    };
    return AppDialog(
      title: Text(widget.existing == null ? 'New vehicle' : 'Edit vehicle'),
      content: SizedBox(
        width: 560,
        child: Form(
          key: form,
          child: FormGrid(children: [
            LabeledField(label: 'Vehicle', controller: _name, required: true, hint: 'e.g. Toyota Hilux pickup', validator: _min2),
            LabeledField(label: 'Plate number', controller: _plate, required: true, hint: 'e.g. Dubai K 48213', validator: _min2),
            FullWidth(DropdownField<String?>(
              label: 'Project',
              value: _projectId,
              items: [null, ...names.keys],
              itemLabel: (id) => id == null ? 'Not on a project' : names[id]!,
              onChanged: (v) => setState(() => _projectId = v),
            )),
            FullWidth(LabeledField(label: 'Remarks', controller: _remarks, maxLines: 3)),
            if (error != null) FullWidth(errorText),
          ]),
        ),
      ),
      actions: dialogActions(_save),
    );
  }
}

String? _min2(String? v) => (v ?? '').trim().length < 2 ? 'Enter at least 2 characters' : null;

// ----------------------------------------------------------------- document

/// Opens the document form. A new document can start with its vehicle chosen.
Future<void> showDocumentDialog(BuildContext context, WidgetRef ref, {ValidityDocument? existing, String? vehicleId, bool staff = false}) async {
  final fileError = await showDialog<String>(context: context, builder: (_) => _DocumentDialog(existing: existing, vehicleId: vehicleId, staff: staff));
  if (fileError == null || !context.mounted) return;
  refreshDocuments(ref);
  fileError.isEmpty ? showSnack(context, 'Document saved') : showSnack(context, 'Document saved, but the file was not uploaded: $fileError', error: true);
}

class _DocumentDialog extends ConsumerStatefulWidget {
  const _DocumentDialog({this.existing, this.vehicleId, this.staff = false});
  final ValidityDocument? existing;
  final String? vehicleId;
  final bool staff;
  @override
  ConsumerState<_DocumentDialog> createState() => _DocumentDialogState();
}

class _DocumentDialogState extends ConsumerState<_DocumentDialog> with _SavesInDialog {
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _number = TextEditingController(text: widget.existing?.number);
  late final _remarks = TextEditingController(text: widget.existing?.remarks);
  late bool _forStaff = widget.existing == null ? widget.staff : !widget.existing!.isVehicle;
  late String? _vehicleId = widget.vehicleId;
  String? _userId;
  late ValidityDocType? _type = widget.existing?.type;
  late DateTime? _issue = widget.existing?.issueDate;
  late DateTime? _expiry = widget.existing?.expiryDate;
  PendingFile? _file;
  bool _removeFile = false;

  @override
  void dispose() {
    _title.dispose();
    _number.dispose();
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final files = await pickFiles(context);
    if (mounted) await _setFile(files);
  }

  Future<void> _setFile(List<PendingFile> files) async {
    if (files.isEmpty) return;
    final problem = files.length > 1 ? 'Add one file per document' : files.first.problem;
    setState(() {
      error = problem;
      if (problem != null) return;
      _file = files.first;
      _removeFile = false;
    });
  }

  void _save() => save((api) async {
        final existing = widget.existing;
        final body = {
          if (existing == null) (_forStaff ? 'userId' : 'vehicleId'): _forStaff ? _userId : _vehicleId,
          'type': _type!.api,
          'title': _type == ValidityDocType.other ? nullIfEmpty(_title.text) : null,
          'number': nullIfEmpty(_number.text),
          'issueDate': _issue == null ? null : apiDate(_issue!),
          'expiryDate': apiDate(_expiry!),
          'remarks': nullIfEmpty(_remarks.text),
        };
        final saved = existing == null ? await api.post<Json>('/documents', body) : await api.patch<Json>('/documents/${existing.id}', body);
        // The document itself is saved by now, so a failed upload must not send it again.
        try {
          final file = _file;
          if (file != null) {
            await api.upload('/documents/${saved['id']}/file', fileName: file.name, bytes: await file.read(), mimeType: mimeFor(file.name));
          } else if (_removeFile) {
            await api.delete('/documents/${saved['id']}/file');
          }
        } catch (e) {
          return ApiException.from(e).message;
        }
        return '';
      });

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    final vehicles = ref.watch(vehiclesProvider).value ?? const <Vehicle>[];
    final staff = ref.watch(documentStaffProvider).value ?? const <AppUser>[];
    final fileName = _file?.name ?? (_removeFile ? null : existing?.fileName);
    return AppDialog(
      title: Text(existing == null ? 'Add document' : 'Edit document'),
      subtitle: existing == null ? null : Text('${existing.ownerName} · ${existing.ownerDetail}'),
      content: SizedBox(
        width: 592,
        child: Form(
          key: form,
          child: FormGrid(children: [
            if (existing == null) ...[
              FullWidth(SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, icon: Icon(LucideIcons.truck, size: 16), label: Text('Vehicle')),
                  ButtonSegment(value: true, icon: Icon(LucideIcons.user, size: 16), label: Text('Staff')),
                ],
                selected: {_forStaff},
                onSelectionChanged: (v) => setState(() {
                  _forStaff = v.first;
                  _type = null;
                }),
              )),
              if (_forStaff)
                DropdownField<String>(
                  key: const ValueKey('staff'),
                  label: 'Staff member',
                  required: true,
                  value: _userId,
                  items: [for (final u in staff) u.id],
                  itemLabel: (id) => staff.firstWhere((u) => u.id == id).name,
                  onChanged: (v) => setState(() => _userId = v),
                )
              else
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  DropdownField<String>(
                    // The list loads after the dialog opens; rebuild so a preselected vehicle shows.
                    key: ValueKey('vehicle-$_vehicleId-${vehicles.length}'),
                    label: 'Vehicle',
                    required: true,
                    value: vehicles.any((v) => v.id == _vehicleId) ? _vehicleId : null,
                    items: [for (final v in vehicles) v.id],
                    itemLabel: (id) => vehicles.firstWhere((v) => v.id == id).label,
                    onChanged: (v) => setState(() => _vehicleId = v),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      final v = await showVehicleDialog(context, ref);
                      if (v != null && mounted) setState(() => _vehicleId = v.id);
                    },
                    icon: const Icon(LucideIcons.plus, size: 16),
                    label: const Text('New vehicle'),
                  ),
                ]),
            ],
            DropdownField<ValidityDocType>(
              key: ValueKey('type-$_forStaff'),
              label: 'Document',
              required: true,
              value: _type,
              items: _forStaff ? ValidityDocType.forStaff : ValidityDocType.forVehicles,
              itemLabel: (t) => t.label,
              onChanged: (v) => setState(() => _type = v),
            ),
            if (_type == ValidityDocType.other) LabeledField(label: 'Document name', controller: _title, required: true),
            LabeledField(label: 'Document number', controller: _number),
            DateField(label: 'Issue date', value: _issue, onChanged: (v) => setState(() => _issue = v)),
            DateField(label: 'Expiry date', value: _expiry, required: true, onChanged: (v) => setState(() => _expiry = v)),
            FullWidth(LabeledField(label: 'Remarks', controller: _remarks, maxLines: 3)),
            FullWidth(FileDropZone(label: 'Drop the scan here', enabled: !saving, onFiles: _setFile, child: Row(children: [
              OutlinedButton.icon(onPressed: _pick, icon: const Icon(LucideIcons.paperclip, size: 16), label: Text(fileName == null ? 'Attach scan or photo' : 'Replace file')),
              const SizedBox(width: 12),
              Expanded(child: Text(fileName ?? 'Optional, up to 25 MB', style: context.tt.bodySmall, overflow: TextOverflow.ellipsis)),
              if (fileName != null)
                IconButton(
                  tooltip: 'Remove file',
                  icon: const Icon(LucideIcons.x, size: 18),
                  onPressed: () => setState(() {
                    _file = null;
                    _removeFile = existing?.fileName != null;
                  }),
                ),
            ]))),
            if (error != null) FullWidth(errorText),
          ]),
        ),
      ),
      actions: dialogActions(_save),
    );
  }
}
