import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/phone_launcher.dart';
import '../../../models/relative_person.dart';
import '../../deal_chat/screens/deal_chat_screen.dart';
import '../data/family_api.dart';
import '../data/family_view.dart';
import '../data/family_view_store.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_errors.dart';
import '../widgets/family_invite_sheet.dart';
import '../widgets/family_widgets.dart';
import 'family_add_screen.dart';
import 'family_edit_screen.dart';
import 'relative_album_screen.dart';

/// Одам карточкаси (макет Person.dc.html / PersonLinked.dc.html): исм, «сизга ким», ҳолат, «AVA'га таклиф қилиш»,
/// қўнғироқ, «Оиласи» (турмуш ўртоғи, фарзандлари, ота-онаси, ака-укаси — `getFamilyView` қатор боғланишларидан,
/// қўшимча сўровсиз), таҳрирлаш / қариндошлик боғланишини таҳрирлаш / вафот этган деб белгилаш / ажрашиш.
/// «Хабар ёзиш» (PersonLinked, эга 12-24): AVA'га уланган тирик қариндош — сервер `openFamilyChat(nodeId)` мавжуд
/// «Буюртма ёзиш» чатини (`deal_chats`, source family) очади; рақам иловага берилмайди ва экранда кўрсатилмайди.
/// Эга қарорлари 12-24: тенг ҳуқуқ, модератор йўқ; ҳар бир аъзо «вафот этган» деб белгилай олади; AVA'га уланган
/// тирик одамнинг исми ва туғилган кунини бошқалар ўзгартира олмайди (сервер ҳам: TREE_CLAIMED_LOCKED).
class FamilyPersonScreen extends StatefulWidget {
  const FamilyPersonScreen({
    super.key,
    required this.store,
    required this.personId,
    required this.personal,
    this.call,
    this.openUrl,
    this.openChat,
  });

  final FamilyViewStore store;
  final String personId;
  final Map<String, RelativePerson> Function() personal;

  /// Тест учун (бўлмаса [callPhone]).
  final Future<bool> Function(String phone)? call;
  final Future<bool> Function(String url)? openUrl;

  /// Тест учун (бўлмаса [DealChatScreen]).
  final Future<void> Function(BuildContext context, String chatId)? openChat;

  @override
  State<FamilyPersonScreen> createState() => _FamilyPersonScreenState();
}

class _FamilyPersonScreenState extends State<FamilyPersonScreen> {
  final String _opId = newFamilyOpId();
  int _opSeq = 0;
  bool _busy = false;

  FamilyApi get _api => widget.store.api;

  String _nextOp() => '$_opId-${_opSeq++}';

  Future<void> _run(Future<void> Function() op, {String doneKey = 'famn_saved'}) async {
    setState(() => _busy = true);
    try {
      await op();
      await widget.store.refresh();
      if (mounted) familySnack(context, context.tr(doneKey));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      await showFamilyError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _markDeceased(FamilyRow p) async {
    // 0 — йил киритилмади (ихтиёрий).
    final year = await familyInputDialog<int>(
      context,
      dialogKey: 'famn_deceased_dialog',
      fieldKey: 'famn_death_year',
      confirmKey: 'famn_deceased_confirm',
      title: context.tr('famn_mark_deceased_title').replaceAll('{name}', KinshipL10n.name(context, p)),
      body: context.tr('famn_mark_deceased_body'),
      label: context.tr('famn_death_year'),
      keyboardType: TextInputType.number,
      maxLength: 4,
      confirmLabel: context.tr('famn_confirm'),
      parse: (ctx, text) {
        final t = text.trim();
        if (t.isEmpty) return (0, null);
        final y = int.tryParse(t);
        final born = p.bornYear ?? 1800;
        if (y == null || y < 1800 || y > DateTime.now().year || y < born) return (null, ctx.tr('famn_err_year'));
        return (y, null);
      },
    );
    if (year == null || !mounted) return;
    await _run(() => _api.setTreePersonDeceased({
          'opId': _nextOp(),
          'nodeId': p.id,
          'isDeceased': true,
          if (year > 0) 'deathYear': year,
        }));
  }

  Future<void> _unmarkDeceased(FamilyRow p) async {
    final ok = await familyConfirm(context, title: context.tr('famn_unmark_deceased_q'));
    if (!ok || !mounted) return;
    await _run(() => _api.setTreePersonDeceased({'opId': _nextOp(), 'nodeId': p.id, 'isDeceased': false}));
  }

  Future<void> _divorce(FamilyView view, FamilyRow p) async {
    final ok = await familyConfirm(
      context,
      title: context.tr('famn_divorce_q').replaceAll('{name}', KinshipL10n.name(context, p)),
      body: context.tr('famn_divorce_body'),
    );
    if (!ok || !mounted) return;
    await _run(() => _api.setTreeMarriage({'opId': _nextOp(), 'aId': view.selfId, 'bId': p.id, 'action': 'divorce'}));
  }

  Future<void> _edit(FamilyRow p) async {
    final personal = widget.personal()[p.id];
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FamilyEditScreen(store: widget.store, person: p, personal: personal),
    ));
  }

  Future<void> _chat(FamilyRow p) async {
    setState(() => _busy = true);
    try {
      final chatId = await _api.openFamilyChat(p.id);
      if (!mounted) return;
      setState(() => _busy = false);
      final open = widget.openChat ??
          (BuildContext ctx, String id) => Navigator.of(ctx).push(MaterialPageRoute<void>(
                builder: (_) => DealChatScreen(chatId: id, myUid: widget.store.uid),
              ));
      await open(context, chatId);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      await showFamilyError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _callNow(String phone) async {
    final ok = await (widget.call ?? callPhone)(phone);
    if (!ok && mounted) familySnack(context, context.tr('famn_err_call'));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final view = widget.store.view ?? FamilyView.empty;
        final p = view.byId(widget.personId);
        if (p == null || !p.visible) {
          return Scaffold(
            appBar: familyAppBar(context, context.tr('rel_title')),
            body: Center(child: Text(context.tr('famn_person_gone'), style: FamilyStyle.secondary)),
          );
        }
        final personal = widget.personal()[p.id];
        final phone = personal?.phone.trim() ?? '';
        final life = KinshipL10n.lifeLine(context, p);
        final birth = p.birthDate;
        return Scaffold(
          backgroundColor: AvaLight.bg,
          appBar: familyAppBar(context, KinshipL10n.name(context, p)),
          body: AbsorbPointer(
            absorbing: _busy,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  decoration: FamilyStyle.card(),
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      FamilyAvatar(person: p, side: p.side, size: 64),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(KinshipL10n.name(context, p),
                                key: const ValueKey('famn_person_name'),
                                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AvaLight.ink)),
                            const SizedBox(height: 2),
                            Text(
                              [KinshipL10n.relation(context, p), ...KinshipL10n.extras(context, p)].join(' · '),
                              style: FamilyStyle.secondary,
                            ),
                            if (life.isNotEmpty) Text(life, key: const ValueKey('famn_person_life'), style: FamilyStyle.secondary),
                            if (birth != null && !p.isDeceased)
                              Text(context.tr('famn_born_on').replaceAll('{date}', KinshipL10n.date(birth)),
                                  style: FamilyStyle.secondary),
                            if (p.claimed) ...[const SizedBox(height: 6), const FamilyAvaBadge()],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (p.claimed && !p.isDeceased) ...[
                  const SizedBox(height: 8),
                  Text(context.tr('famn_claimed_hint'), key: const ValueKey('famn_claimed_hint'), style: FamilyStyle.secondary),
                ],
                if (p.canInvite) ...[
                  const SizedBox(height: 16),
                  FamilyPrimaryButton(
                    key: const ValueKey('famn_invite_btn'),
                    label: context.tr('famn_invite_btn'),
                    icon: Icons.person_add_alt_1_outlined,
                    onPressed: () => showFamilyInviteSheet(context,
                        api: _api, person: p, knownPhone: phone, openUrl: widget.openUrl),
                  ),
                ],
                if (phone.isNotEmpty && !p.isDeceased) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('famn_call_btn'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: () => _callNow(phone),
                    icon: const Icon(Icons.call_outlined),
                    label: Text(context.tr('famn_call')),
                  ),
                ],
                if (p.claimed && !p.isDeceased && !p.isSelf) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('famn_chat_btn'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: () => _chat(p),
                    icon: const Icon(Icons.chat_bubble_outline_rounded),
                    label: Text(context.tr('famn_chat')),
                  ),
                ],
                _familySection(view, p),
                const SizedBox(height: 16),
                Container(
                  decoration: FamilyStyle.card(),
                  child: Column(
                    children: [
                      if (!p.claimed)
                        _action('famn_edit_btn', Icons.edit_outlined, context.tr('famn_edit'), () => _edit(p)),
                      if (!p.isSelf)
                        _action('famn_relink_btn', Icons.account_tree_outlined, context.tr('famn_relink'), () {
                          Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => FamilyAddScreen(
                                store: widget.store, existingNodeId: p.id, personal: widget.personal),
                          ));
                        }),
                      if (personal != null)
                        _action('famn_album_btn', Icons.photo_library_outlined, context.tr('famn_album'), () {
                          Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => RelativeAlbumScreen(userId: widget.store.uid, person: personal),
                          ));
                        }),
                      if (p.isCurrentSpouse)
                        _action('famn_divorce_btn', Icons.link_off_rounded, context.tr('famn_divorce'),
                            () => _divorce(view, p)),
                      if (!p.isDeceased)
                        _action('famn_mark_deceased_btn', Icons.local_florist_outlined, context.tr('famn_mark_deceased'),
                            () => _markDeceased(p))
                      else
                        _action('famn_unmark_deceased_btn', Icons.undo_rounded, context.tr('famn_unmark_deceased'),
                            () => _unmarkDeceased(p)),
                    ],
                  ),
                ),
                if (_busy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _action(String key, IconData icon, String label, VoidCallback onTap) => ListTile(
        key: ValueKey(key),
        minVerticalPadding: 14,
        leading: Icon(icon, color: AvaLight.ink2),
        title: Text(label, style: const TextStyle(fontSize: 15, color: AvaLight.ink)),
        trailing: const Icon(Icons.chevron_right_rounded, color: AvaLight.ink2),
        onTap: onTap,
      );

  void _open(FamilyRow r) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => FamilyPersonScreen(store: widget.store, personId: r.id, personal: widget.personal),
      ));

  /// «Оиласи» (макет): «Турмуш ўртоғи», «Фарзандлари», «Ота-онаси», «Ака-ука, опа-сингиллари» — номлар (босилса
  /// карточкаси). Placeholder кўрсатилмайди; бўш қатор йўқ.
  Widget _familySection(FamilyView view, FamilyRow p) {
    final spouse = view.spouseOf(p);
    final lines = <(String, List<FamilyRow>)>[
      if (spouse != null) ('spouse', [spouse]),
      ('children', view.childrenOf(p)),
      ('parents', view.parentsOf(p)),
      ('siblings', view.siblingsOf(p)),
    ].where((l) => l.$2.isNotEmpty).toList();
    if (lines.isEmpty) return const SizedBox.shrink();
    final dead = context.tr('famn_fam_deceased');
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Container(
        key: const ValueKey('famn_person_family'),
        decoration: FamilyStyle.card(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('famn_their_family'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AvaLight.ink)),
            for (final (kind, people) in lines) ...[
              const SizedBox(height: 10),
              Column(
                key: ValueKey('famn_fam_$kind'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.tr('famn_fam_$kind'), style: FamilyStyle.secondary),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 4,
                    runSpacing: 2,
                    children: [
                      for (var i = 0; i < people.length; i++)
                        InkWell(
                          key: ValueKey('famn_famp_${people[i].id}'),
                          onTap: () => _open(people[i]),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              '${KinshipL10n.name(context, people[i])}'
                              '${people[i].isDeceased ? ' $dead' : ''}${i < people.length - 1 ? ',' : ''}',
                              style: const TextStyle(fontSize: 15, color: AvaLight.ink),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
