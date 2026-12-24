import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../shared/widgets/load_error_view.dart';
import '../data/family_messages_api.dart';
import '../widgets/family_errors.dart';
import '../widgets/family_widgets.dart';

/// Робот эслатмалари созламаси (S5 §9.4; `getFamilySettings` / `setFamilySettings`). Туғилган кун: даражага қараб
/// (сукут) · фақат энг яқинлар · ҳамма · ўчиқ («ўчиқ» туғилган кун push'ини тўхтатади, эга 12-24); ўша куни ҳам;
/// маросимлар; оилавий хабар push'и (ўчирилса ҳам бекор қилиш хабари боради — эга §17а-4). Қоида СЕРВЕРДА.
class FamilyRobotSettingsScreen extends StatefulWidget {
  const FamilyRobotSettingsScreen({super.key, required this.api});
  final FamilyMessagesApi api;

  @override
  State<FamilyRobotSettingsScreen> createState() => _FamilyRobotSettingsScreenState();
}

class _FamilyRobotSettingsScreenState extends State<FamilyRobotSettingsScreen> {
  FamilyRobotSettings? _s;
  Object? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final st = await widget.api.getSettings();
      if (mounted) setState(() => _s = st.settings);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save(Map<String, dynamic> patch) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final s = await widget.api.setSettings(patch);
      if (!mounted) return;
      setState(() => _s = s);
      familySnack(context, context.tr('fam_set_saved'));
    } catch (e) {
      if (mounted) await showFamilyError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      backgroundColor: AvaLight.bg,
      appBar: familyAppBar(context, context.tr('fam_robot_settings')),
      body: _error != null
          ? LoadErrorView(error: _error, onRetry: _load)
          : s == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text(context.tr('fam_set_robot_time'), style: FamilyStyle.secondary),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(context.tr('fam_set_bd'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    ),
                    RadioGroup<String>(
                      groupValue: s.bdMode,
                      onChanged: (v) {
                        if (v != null && v != s.bdMode && !_saving) unawaited(_save({'bdMode': v}));
                      },
                      child: Column(children: [
                        for (final mode in FamilyRobotSettings.bdModes)
                          RadioListTile<String>(
                            key: ValueKey('fam_set_bd_$mode'),
                            value: mode,
                            title: Text(context.tr('fam_set_bd_$mode')),
                          ),
                      ]),
                    ),
                    SwitchListTile(
                      key: const ValueKey('fam_set_bd_dayof'),
                      value: s.bdDayOf,
                      onChanged: s.bdMode == 'off' || _saving ? null : (v) => _save({'bdDayOf': v}),
                      title: Text(context.tr('fam_set_bd_dayof')),
                    ),
                    const Divider(),
                    SwitchListTile(
                      key: const ValueKey('fam_set_cer'),
                      value: s.ceremonyMode != 'off',
                      onChanged: _saving ? null : (v) => _save({'ceremonyMode': v ? 'auto' : 'off'}),
                      title: Text(context.tr('fam_set_cer')),
                    ),
                    SwitchListTile(
                      key: const ValueKey('fam_set_msg_push'),
                      value: s.msgPush,
                      onChanged: _saving ? null : (v) => _save({'msgPush': v}),
                      title: Text(context.tr('fam_set_msg_push')),
                      subtitle: Text(context.tr('fam_set_msg_push_sub')),
                    ),
                  ],
                ),
    );
  }
}
