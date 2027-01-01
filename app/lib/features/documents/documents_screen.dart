import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/data.dart';
import '../../core/files.dart';
import '../../core/format.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import 'document_forms.dart';

enum _View {
  all('All'),
  vehicles('Vehicles'),
  staff('Staff'),
  fleet('Vehicle list');

  const _View(this.label);
  final String label;
}

BadgeTone _tone(ValidityStatus s) => switch (s) {
      ValidityStatus.expired => BadgeTone.critical,
      ValidityStatus.expiring => BadgeTone.warning,
      ValidityStatus.valid => BadgeTone.success,
    };

/// Vehicle papers and staff IDs, soonest expiry first.
class DocumentsScreen extends ConsumerStatefulWidget {
  const DocumentsScreen({super.key});
  @override
  ConsumerState<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends ConsumerState<DocumentsScreen> {
  _View _view = _View.all;
  ValidityStatus? _status;
  String _search = '';

  Future<void> _delete(ValidityDocument d) async {
    if (!await confirm(context, 'Delete document', 'Delete ${d.label} of ${d.ownerName}? Its file is deleted too.', destructive: true, confirmLabel: 'Delete') || !mounted) return;
    await runAction(context, () async {
      await ref.read(apiProvider).delete('/documents/${d.id}');
      refreshDocuments(ref);
    }, success: 'Document deleted');
  }

  Future<void> _deleteVehicle(Vehicle v) async {
    if (!await confirm(context, 'Delete vehicle', 'Delete ${v.label} and all its documents?', destructive: true, confirmLabel: 'Delete') || !mounted) return;
    await runAction(context, () async {
      await ref.read(apiProvider).delete('/vehicles/${v.id}');
      refreshDocuments(ref);
    }, success: 'Vehicle deleted');
  }

  Widget _documentMenu(ValidityDocument d) => PopupMenuButton<String>(
        tooltip: 'Actions',
        icon: Icon(LucideIcons.ellipsis, size: 18, color: context.pal.muted),
        onSelected: (v) => switch (v) {
          'open' => openRemoteFile(context, ref, path: '/documents/${d.id}/file', id: d.id, fileName: d.fileName!),
          'edit' => showDocumentDialog(context, ref, existing: d),
          _ => _delete(d),
        },
        itemBuilder: (_) => [
          if (d.fileName != null) const PopupMenuItem(value: 'open', child: Text('Open file')),
          const PopupMenuItem(value: 'edit', child: Text('Edit or renew')),
          const PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(validityDocumentsProvider);
    return PageBody(
      title: 'Vehicle & staff documents',
      subtitle: 'Expiry dates of vehicle papers and staff IDs, with alerts before they run out',
      onRefresh: () async => refreshDocuments(ref),
      actions: [
        OutlinedButton.icon(onPressed: () => showVehicleDialog(context, ref), icon: const Icon(LucideIcons.truck, size: 18), label: const Text('New vehicle')),
        FilledButton.icon(
          onPressed: () => showDocumentDialog(context, ref, staff: _view == _View.staff),
          icon: const Icon(LucideIcons.plus, size: 18),
          label: const Text('Add document'),
        ),
      ],
      children: [
        async.when(
          loading: () => const LoadingView(rows: 5),
          error: (e, _) => ErrorView(e, onRetry: () => refreshDocuments(ref)),
          data: (all) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _tiles(all),
            const SizedBox(height: 16),
            TableTabs(labels: [for (final v in _View.values) v.label], selected: _view.index, onSelect: (i) => setState(() => _view = _View.values[i])),
            const SizedBox(height: 8),
            _view == _View.fleet ? _fleet(all) : _documents(all),
          ]),
        ),
      ],
    );
  }

  void _toggleStatus(ValidityStatus s) => setState(() {
        _status = _status == s ? null : s;
        if (_view == _View.fleet) _view = _View.all;
      });

  Widget _tiles(List<ValidityDocument> all) {
    // Phones get one compact row, so the list starts higher on the screen.
    if (MediaQuery.sizeOf(context).width < 600) {
      return Row(children: [
        for (final s in ValidityStatus.values) ...[
          if (s != ValidityStatus.values.first) const SizedBox(width: 8),
          Expanded(child: _compactTile(s, all.where((d) => d.status == s).length)),
        ],
      ]);
    }
    Widget tile(ValidityStatus s, IconData icon) => StatTile(
          label: s.label,
          value: '${all.where((d) => d.status == s).length}',
          icon: icon,
          tone: _tone(s),
          footnote: _status == s ? 'Showing only these' : null,
          onTap: () => _toggleStatus(s),
        );
    return ResponsiveGrid(minItemWidth: 160, children: [
      tile(ValidityStatus.expired, LucideIcons.circleAlert),
      tile(ValidityStatus.expiring, LucideIcons.timer),
      tile(ValidityStatus.valid, LucideIcons.circleCheck),
    ]);
  }

  Widget _compactTile(ValidityStatus s, int count) {
    final p = context.pal;
    final (soft, strong) = toneColors(context, _tone(s));
    return Material(
      color: _status == s ? soft : p.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.radius), side: BorderSide(color: _status == s ? strong : p.border)),
      child: InkWell(
        onTap: () => _toggleStatus(s),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$count', style: context.tt.titleLarge?.copyWith(color: strong)),
            Text(s.label, style: context.tt.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
      ),
    );
  }

  Widget _documents(List<ValidityDocument> all) {
    final list = [
      for (final d in all)
        if ((_status == null || d.status == _status) &&
            (_view == _View.all || d.isVehicle == (_view == _View.vehicles)) &&
            '${d.ownerName} ${d.ownerDetail} ${d.label} ${d.number ?? ''}'.toLowerCase().contains(_search))
          d,
    ];
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final empty = all.isEmpty
        ? const EmptyState('Add a vehicle or staff document with its expiry date, and it will show here.', title: 'No documents yet', icon: LucideIcons.idCard, tone: BadgeTone.brand)
        : const EmptyState('No documents match.', icon: LucideIcons.search);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          flex: wide ? 0 : 1,
          child: SizedBox(
            width: wide ? 360 : null,
            child: TextField(
              decoration: const InputDecoration(prefixIcon: Icon(LucideIcons.search, size: 16), hintText: 'Search name, plate or number', isDense: true),
              onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
            ),
          ),
        ),
        if (_status != null) ...[
          const SizedBox(width: 8),
          TextButton.icon(onPressed: () => setState(() => _status = null), icon: const Icon(LucideIcons.x, size: 16), label: Text(_status!.label)),
        ],
      ]),
      const SizedBox(height: 12),
      if (wide)
        DataTableCard(
          itemLabel: 'documents',
          pageSize: 20,
          empty: empty,
          onRowTap: (i) => showDocumentDialog(context, ref, existing: list[i]),
          columns: const [
            TableCol('Vehicle / staff', flex: 4),
            TableCol('Document', flex: 3),
            TableCol('Number', flex: 3),
            TableCol('Expires', flex: 3),
            TableCol('Status', flex: 2),
            TableCol('', align: TextAlign.right),
          ],
          rows: [
            for (final d in list)
              [
                Row(children: [
                  IconBadge(d.isVehicle ? LucideIcons.truck : LucideIcons.user, size: 32),
                  const SizedBox(width: 10),
                  Expanded(child: _twoLines(d.ownerName, d.ownerDetail)),
                ]),
                Row(children: [
                  Flexible(child: Text(d.label, overflow: TextOverflow.ellipsis)),
                  if (d.fileName != null) ...[const SizedBox(width: 6), Icon(LucideIcons.paperclip, size: 14, color: context.pal.faint)],
                ]),
                Text(d.number ?? '—', overflow: TextOverflow.ellipsis),
                _twoLines(fmtDate(d.expiryDate), d.daysLabel),
                StatusBadge(d.status.label, tone: _tone(d.status)),
                _documentMenu(d),
              ],
          ],
        )
      else if (list.isEmpty)
        empty
      else
        for (final d in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _card(
              icon: d.isVehicle ? LucideIcons.truck : LucideIcons.user,
              title: d.ownerName,
              subtitle: d.ownerDetail,
              menu: _documentMenu(d),
              onTap: () => showDocumentDialog(context, ref, existing: d),
              footer: Row(children: [
                Expanded(child: _twoLines(d.label, '${fmtDate(d.expiryDate)} · ${d.daysLabel}')),
                const SizedBox(width: 8),
                StatusBadge(d.status.label, tone: _tone(d.status)),
              ]),
            ),
          ),
    ]);
  }

  Widget _fleet(List<ValidityDocument> all) => ref.watch(vehiclesProvider).when(
        loading: () => const LoadingView(),
        error: (e, _) => ErrorView(e, onRetry: () => refreshDocuments(ref)),
        data: (vehicles) => vehicles.isEmpty
            ? const EmptyState('Add your vehicles, then add their registration and insurance.', title: 'No vehicles yet', icon: LucideIcons.truck, tone: BadgeTone.brand)
            : ResponsiveGrid(minItemWidth: 300, children: [
                for (final v in vehicles)
                  _card(
                    icon: LucideIcons.truck,
                    title: v.name,
                    subtitle: v.plateNumber,
                    onTap: () => showVehicleDialog(context, ref, v),
                    menu: PopupMenuButton<String>(
                      tooltip: 'Actions',
                      icon: Icon(LucideIcons.ellipsis, size: 18, color: context.pal.muted),
                      onSelected: (a) => switch (a) {
                        'add' => showDocumentDialog(context, ref, vehicleId: v.id),
                        'edit' => showVehicleDialog(context, ref, v),
                        _ => _deleteVehicle(v),
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'add', child: Text('Add document')),
                        PopupMenuItem(value: 'edit', child: Text('Edit')),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                    footer: Row(children: [
                      Expanded(child: Text(v.projectName ?? 'Not on a project', style: context.tt.bodySmall, overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 8),
                      _vehicleStatus(all.where((d) => d.vehicleId == v.id)),
                    ]),
                  ),
              ]),
      );

  /// The worst status among the vehicle's documents.
  Widget _vehicleStatus(Iterable<ValidityDocument> docs) {
    if (docs.isEmpty) return const StatusBadge('No documents');
    final worst = ValidityStatus.values.firstWhere((s) => docs.any((d) => d.status == s));
    return StatusBadge(worst.label, tone: _tone(worst));
  }

  Widget _twoLines(String a, String b) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(a, style: context.tt.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
        Text(b, style: context.tt.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
      ]);

  Widget _card({required IconData icon, required String title, required String subtitle, required Widget menu, required VoidCallback onTap, required Widget footer}) {
    final p = context.pal;
    return Material(
      color: p.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.radius), side: BorderSide(color: p.border)),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(children: [
            Row(children: [IconBadge(icon), const SizedBox(width: 12), Expanded(child: _twoLines(title, subtitle)), menu]),
            const SizedBox(height: 10),
            Divider(height: 1, color: p.border),
            const SizedBox(height: 10),
            footer,
          ]),
        ),
      ),
    );
  }
}
