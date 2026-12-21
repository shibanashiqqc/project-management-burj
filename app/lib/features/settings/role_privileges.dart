import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';

/// Privileges included in another one: the server always adds them.
const _impliedBy = {Perm.viewAllProjects: Perm.manageProjects, Perm.viewFinance: Perm.manageFinance};

final rolePrivilegesProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).get<Map<String, dynamic>>('/permissions'));

/// Main Admin: tick what each role may do.
class RolePrivilegesSection extends ConsumerStatefulWidget {
  const RolePrivilegesSection({super.key});
  @override
  ConsumerState<RolePrivilegesSection> createState() => _RolePrivilegesSectionState();
}

class _RolePrivilegesSectionState extends ConsumerState<RolePrivilegesSection> {
  Map<String, dynamic>? _data;
  String? _saving;

  Future<void> _apply(Future<Map<String, dynamic>> Function() call, {String? success}) async {
    await runAction(context, () async {
      final res = await call();
      setState(() => _data = res);
    }, success: success);
  }

  Future<void> _toggle(String role, Set<String> current, String perm, bool on) async {
    final next = {...current};
    if (on) {
      next.add(perm);
    } else {
      next.remove(perm);
    }
    setState(() => _saving = role);
    await _apply(() => ref.read(apiProvider).put<Map<String, dynamic>>('/permissions/$role', {'permissions': next.toList()}));
    if (mounted) setState(() => _saving = null);
  }

  Future<void> _reset() async {
    if (!await confirm(context, 'Reset privileges?', 'Every role goes back to the standard privileges. People keep their roles.', confirmLabel: 'Reset')) return;
    if (!mounted) return;
    await _apply(() => ref.read(apiProvider).post<Map<String, dynamic>>('/permissions/reset'), success: 'Privileges reset');
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(rolePrivilegesProvider);
    final p = context.pal;
    return SectionCard(
      title: 'Roles & privileges',
      subtitle: 'Choose what each role can do. The Main Admin can always do everything. Changes apply right away.',
      icon: LucideIcons.shieldCheck,
      action: TextButton.icon(onPressed: _reset, icon: const Icon(LucideIcons.rotateCcw, size: 16), label: const Text('Reset')),
      child: async.when(
        loading: () => const LoadingView(),
        error: (e, _) => ErrorView(e),
        data: (fetched) {
          final data = _data ?? fetched;
          final perms = (data['permissions'] as List).cast<Map<String, dynamic>>();
          final roles = (data['roles'] as List).cast<Map<String, dynamic>>();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final r in roles)
              Builder(builder: (context) {
                final role = Role.parse(r['role'] as String);
                final granted = (r['permissions'] as List).cast<String>().toSet();
                return ExpansionTile(
                  key: Key('privileges-${role.api}'),
                  tilePadding: EdgeInsets.zero,
                  shape: const Border(),
                  collapsedShape: const Border(),
                  title: Text(role.label, style: context.tt.titleSmall),
                  subtitle: Text(
                    granted.isEmpty ? 'Only sees projects they are on' : perms.where((x) => granted.contains(x['key'])).map((x) => x['label']).join(' · '),
                    style: TextStyle(color: p.muted, fontSize: 12.5),
                  ),
                  trailing: _saving == role.api ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : null,
                  children: [
                    for (final x in perms)
                      Builder(builder: (context) {
                        final key = x['key'] as String;
                        final includedBy = _impliedBy[key];
                        final locked = includedBy != null && granted.contains(includedBy);
                        return SwitchListTile(
                          key: Key('privilege-${role.api}-$key'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: granted.contains(key),
                          onChanged: _saving != null || locked ? null : (v) => _toggle(role.api, granted, key, v),
                          title: Text(x['label'] as String),
                          subtitle: Text(
                            locked ? 'Included with ${perms.firstWhere((y) => y['key'] == includedBy)['label']}' : x['description'] as String,
                            style: TextStyle(color: p.muted, fontSize: 12.5),
                          ),
                        );
                      }),
                    const SizedBox(height: 8),
                  ],
                );
              }),
          ]);
        },
      ),
    );
  }
}
