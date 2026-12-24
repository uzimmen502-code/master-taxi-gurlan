import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/phone_launcher.dart';
import '../../../models/relative_person.dart';
import '../data/family_api.dart';
import '../data/family_view.dart';
import '../data/family_view_store.dart';
import '../l10n/kinship_l10n.dart';
import '../widgets/family_errors.dart';
import '../widgets/family_invite_sheet.dart';
import '../widgets/family_widgets.dart';
import 'family_edit_screen.dart';
import 'relative_album_screen.dart';

/// Одам карточкаси (макет Person.dc.html): исм, «сизга ким», ҳолат, «AVA'га таклиф қилиш», қўнғироқ, «Оиласи»
/// (турмуш ўртоғи + фарзандлари — авлодлар жавобидан), таҳрирлаш / вафот этган деб белгилаш / ажрашиш.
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
  });

  final FamilyViewStore store;
  final String personId;
  final Map<String, RelativePerson> Function() personal;

  /// Тест учун (бўлмаса [callPhone]).
  final Future<bool> Function(String phone)? call;
  final Future<bool> Function(String url)? openUrl;

  @override
  State<FamilyPersonScreen> createState() => _FamilyPersonScreenState();
}

class _FamilyPersonScreenState extends State<FamilyPersonScreen> {
  final String _opId = newFamilyOpId();
  int _opSeq = 0;
  bool _busy = false;
  Future<List<FamilyGenRow>>? _family;

  FamilyApi get _api => widget.store.api;

  String _nextOp() => '$_opId-${_opSeq++}';

  @override
  void initState() {
    super.initState();
    _family = widget.store.generations(widget.personId).catchError((Object e) {
      debugPrint('[Family] action=person_family result=error errorCode=${familyErrorCode(e)}');
      return <FamilyGenRow>[];
    });
  }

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
                _familySection(view, p),
                const SizedBox(height: 16),
                Container(
                  decoration: FamilyStyle.card(),
                  child: Column(
                    children: [
                      if (!p.claimed)
                        _action('famn_edit_btn', Icons.edit_outlined, context.tr('famn_edit'), () => _edit(p)),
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

  /// «Оиласи»: турмуш ўртоқлари (авлод 0 даги `pairIds`) ва фарзандлари (авлод 1, `parentIds` да шу одам).
  /// Ота-онаси ҚАТОРИ ЙЎҚ — `getFamilyView` Row'ида ота-она id'лари берилмайди (API gap, ҳисоботда).
  Widget _familySection(FamilyView view, FamilyRow p) => FutureBuilder<List<FamilyGenRow>>(
        future: _family,
        builder: (context, snap) {
          final gen = snap.data ?? const <FamilyGenRow>[];
          FamilyGenRow? root;
          for (final g in gen) {
            if (g.id == p.id) root = g;
          }
          final spouses = [
            for (final id in root?.pairIds ?? const <String>[])
              if (view.byId(id) case final r? when r.visible) r,
          ];
          final kids = [
            for (final g in gen)
              if (g.gen == 1 && g.parentIds.contains(p.id))
                if (view.byId(g.id) case final r? when r.visible) r,
          ];
          if (spouses.isEmpty && kids.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Column(
              key: const ValueKey('famn_person_family'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Text(context.tr('famn_their_family'),
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AvaLight.ink2)),
                ),
                Container(
                  decoration: FamilyStyle.card(),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    children: [
                      for (final r in [...spouses, ...kids])
                        FamilyPersonTile(
                          row: r,
                          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) =>
                                FamilyPersonScreen(store: widget.store, personId: r.id, personal: widget.personal),
                          )),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      );
}
