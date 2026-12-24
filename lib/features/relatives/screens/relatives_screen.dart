import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/relative_event.dart';
import '../../../models/relative_person.dart';
import '../../../models/tree_link_invite.dart';
import '../../../repositories/relatives_repository.dart';
import '../../../repositories/tree_repository.dart';
import '../../../shared/widgets/load_error_view.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules, AvaBubbleScope;
import '../../assistant/guide/ava_guide.dart';
import '../../supermarket/data/holiday_repository.dart';
import '../../supermarket/screens/sm_holiday_screen.dart' show openHolidayBasket;
import '../data/family_api.dart';
import '../data/family_messages_api.dart';
import '../data/family_view.dart';
import '../data/family_view_store.dart';
import '../data/pending_tree_invite.dart';
import '../l10n/kinship_l10n.dart';
import '../utils/relative_birthdays.dart';
import '../widgets/family_errors.dart';
import '../widgets/family_old_dates_sheet.dart';
import '../widgets/family_widgets.dart';
import '../widgets/relative_upcoming_birthdays.dart';
import '../widgets/tree_link_invites_sheet.dart';
import 'family_add_screen.dart';
import 'family_claim_screen.dart';
import 'family_direction_screen.dart';
import 'family_generations_screen.dart';
import 'family_message_compose_screen.dart';
import 'family_messages_screen.dart';
import 'tree_history_screen.dart';

/// «Қариндошларим» — оилавий тармоқ бош экрани (S2, эга тасдиқлаган макет 2026-12-24, Main.dc.html):
/// «Мен» карточкаси, йўналишлар (Яқин оилам · Отам томони · Онам томони · Турмуш ўртоғим томони; Q3 «Бошқа
/// қариндошлар» — одами бўлса), «Шажарани кўриш», «Қариндош қўшиш». Бўш йўналиш КЎРСАТИЛМАЙДИ (§22б).
/// Маълумот — фақат сервер `getFamilyView` (қариндошлик серверда ҳисобланади) + маҳаллий нусха (офлайн).
/// Эски 3 таб (Рўйхат / Насаб дарахти / Саналар), график шажара ва экспорт олиб ташланди (эга 12-24, аудит §7).
class RelativesScreen extends StatefulWidget {
  const RelativesScreen({
    super.key,
    this.openTreeInvites = false,
    this.openAddForm = false,
    this.phone,
    this.store,
    this.personal,
    this.incomingInvites,
    this.oldDatesAdd,
    this.oldEvents,
    this.messagesApi,
    this.openMessages = false,
    this.openMessageId,
  });

  /// `ensureMyTree` (idempotent, server sinxroni: eski ro'yxat shajaraga ko'chadi, tugallanmagan claim davomi) —
  /// ilova sessiyasida telefon uchun BIR MARTA (audit 12-07). Xato bo'lsa — keyingi ochilishda qayta.
  static final Set<String> _treeEnsured = <String>{};

  @visibleForTesting
  static void resetTreeEnsuredForTest() => _treeEnsured.clear();

  /// Sessiyada birinchi marta bo'lsa `true` (chaqirish kerak).
  @visibleForTesting
  static bool claimTreeEnsure(String phone) => _treeEnsured.add(phone);

  @visibleForTesting
  static void releaseTreeEnsure(String phone) => _treeEnsured.remove(phone);

  /// Push «шажарага таклиф» — келган таклифни очиш.
  final bool openTreeInvites;

  /// Бош саҳифа «Яқинларингиз туғилган кунини қўшинг» карточкасидан — қўшиш экрани очилади (эга 2026-11-26).
  final bool openAddForm;

  /// Тест учун (бўлмаса SharedPreferences `user_phone`).
  final String? phone;
  final FamilyViewStore? store;

  /// Шахсий рўйхат (телефон, альбом, туғилган кун саватчаси) — тест учун; бўлмаса [RelativesRepository.watchPeople].
  final Stream<List<RelativePerson>>? personal;

  /// Келган (AVA push) таклифлар — тест учун; бўлмаса [TreeRepository.watchIncomingInvites].
  final Stream<List<TreeLinkInvite>>? incomingInvites;

  /// Эски «Саналар»дан танланганларни оилавий хабар қилиш (тест учун). null — оилавий хабарлар очиқ бўлса
  /// (`getFamilySettings.features.messages`) ҳар бири учун ёзиш экрани олдиндан тўлдирилиб очилади
  /// ([familyPrefillFromOldEvent], S5 `sendFamilyMessage`); ёпиқ бўлса рўйхат кўрсатилмайди ([FamilyOldDates]).
  final Future<void> Function(List<RelativeEvent> picked)? oldDatesAdd;

  /// Тест учун (бўлмаса [RelativesRepository.watchEvents] — фақат [oldDatesAdd] берилса ўқилади).
  final Future<List<RelativeEvent>> Function()? oldEvents;

  /// S5 оилавий хабарлар (тест учун; бўлмаса [FirebaseFamilyMessagesApi]).
  final FamilyMessagesApi? messagesApi;

  /// Push `screen:'relatives', tab:'messages'` — «Оилавий хабарлар» очилади ([openMessageId] — тафсилот ҳам).
  final bool openMessages;
  final String? openMessageId;

  /// Босқичлар (features) — сессияда 30 дақиқа кеш (ҳар очилишда callable эмас, 37-банд).
  static ({String uid, FamilySettingsState state, DateTime at})? _featuresCache;

  @visibleForTesting
  static void resetFeaturesCacheForTest() => _featuresCache = null;

  @override
  State<RelativesScreen> createState() => _RelativesScreenState();
}

class _RelativesScreenState extends State<RelativesScreen> {
  String? _phone;
  FamilyViewStore? _store;
  bool _ownStore = false;
  StreamSubscription<List<RelativePerson>>? _personalSub;
  Map<String, RelativePerson> _personal = const {};
  Stream<List<TreeLinkInvite>>? _invites;
  bool _invitesPrompted = false;
  bool _addOpened = false;

  /// «Саватча тайёрлаш» — туғилган кун саватчаси очиқ бўлсагина (эга 2026-11-26).
  bool _birthdayBasket = false;

  /// S5: шу фойдаланувчига очиқ қисмлар (сервер босқичлари). null — ҳали маълум эмас / хато (кўрсатилмайди).
  FamilySettingsState? _features;
  late final FamilyMessagesApi _messagesApi = widget.messagesApi ?? FirebaseFamilyMessagesApi();
  bool _messagesOpened = false;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
    // Бўлим йўриқномаси (эга 2026-12-20, G2): ① йўналишлар ② «Қариндош қўшиш» ③ «Шажарани кўриш».
    avaGuideEnter(context, AvaGuideSections.relatives, actions: {AvaGuideActions.addRelative: _openAdd});
  }

  Future<void> _init() async {
    var phone = widget.phone;
    if (phone == null) {
      final prefs = await SharedPreferences.getInstance();
      phone = canonicalPhoneId(prefs.getString('user_phone') ?? '');
    }
    if (!mounted) return;
    final ok = phone.length >= 12;
    setState(() {
      _phone = phone;
      if (ok) {
        _store = widget.store ?? FamilyViewStore(uid: phone!);
        _ownStore = widget.store == null;
        _invites = widget.incomingInvites ?? TreeRepository().watchIncomingInvites(phone!);
      }
    });
    if (!ok) return;
    _personalSub = (widget.personal ?? RelativesRepository().watchPeople(phone)).listen(
      (list) {
        if (mounted) setState(() => _personal = {for (final p in list) p.id: p});
      },
      onError: (Object e) => debugPrint('[Family] action=personal_watch result=error ${e.runtimeType}'),
    );
    final store = _store!;
    unawaited(store.init());
    if (widget.store == null) unawaited(_checkHoliday());
    _ensureTreeOnce(phone, store);
    if (widget.openTreeInvites) unawaited(_promptInvites());
    final uid = phone;
    if (widget.openMessages && !_messagesOpened) {
      _messagesOpened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openMessages(messageId: widget.openMessageId));
      });
    }
    unawaited(_loadFeatures(uid).then((f) {
      if (!mounted) return;
      final onAdd = widget.oldDatesAdd ?? (f?.messages == true ? _addOldDates : null);
      unawaited(FamilyOldDates.maybeShow(context,
          uid: uid,
          load: widget.oldEvents ?? () => RelativesRepository().watchEvents(uid).first,
          onAdd: onAdd));
    }));
    if (widget.openAddForm && !_addOpened) {
      _addOpened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openAdd();
      });
    }
  }

  Future<FamilySettingsState?> _loadFeatures(String uid) async {
    final c = RelativesScreen._featuresCache;
    if (c != null && c.uid == uid && DateTime.now().difference(c.at) < const Duration(minutes: 30)) {
      if (mounted) setState(() => _features = c.state);
      return c.state;
    }
    try {
      final st = await _messagesApi.getSettings();
      RelativesScreen._featuresCache = (uid: uid, state: st, at: DateTime.now());
      if (mounted) setState(() => _features = st);
      return st;
    } catch (e) {
      debugPrint('[Family] action=getFamilySettings result=error errorCode=${familyErrorCode(e)} ${e.runtimeType}');
      return null;
    }
  }

  Future<void> _openMessages({String? messageId}) async {
    final store = _store;
    if (store == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FamilyMessagesScreen(store: store, api: _messagesApi, openMessageId: messageId),
    ));
  }

  /// Эски «Саналар»дан танланганлар — ҳар бири учун ёзиш экрани (олувчиларни одам ўзи танлайди).
  Future<void> _addOldDates(List<RelativeEvent> picked) async {
    final store = _store;
    if (store == null) return;
    for (final e in picked) {
      if (!mounted) return;
      await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) => FamilyMessageComposeScreen(store: store, api: _messagesApi, prefill: familyPrefillFromOldEvent(e)),
      ));
    }
  }

  /// Эски рўйхат шажарага кўчиши ва тугалланмаган «Ҳа, бу менман» давоми — сессияда бир марта; бирор нарса кўчса —
  /// кўриниш янгиланади (эски шаклдаги маълумоти бор фойдаланувчи ҳам қариндошларини кўради).
  void _ensureTreeOnce(String phone, FamilyViewStore store) {
    if (!RelativesScreen.claimTreeEnsure(phone)) return;
    unawaited(store.api.ensureMyTree().then((res) {
      final migrated = res['migrated'];
      if (migrated is num && migrated > 0) unawaited(store.refresh());
    }).catchError((Object e) {
      debugPrint('[Family] action=ensureMyTree result=error errorCode=${familyErrorCode(e)}');
      RelativesScreen.releaseTreeEnsure(phone);
    }));
  }

  Future<void> _checkHoliday() async {
    try {
      final ok = await holidayAvailable(smOpenable: ServiceConfigHolder.isOpenable('supermarket'));
      final birthday = ok && (HolidayCatalogCache.cached?.occasions ?? const []).any((o) => o.isBirthday);
      if (mounted && birthday != _birthdayBasket) setState(() => _birthdayBasket = birthday);
    } catch (_) {
      /* саватча йўқ — карточка кўринмайди */
    }
  }

  Future<void> _promptInvites() async {
    if (_invitesPrompted || _invites == null) return;
    _invitesPrompted = true;
    try {
      final list = await _invites!.first;
      if (!mounted || list.isEmpty) return;
      await _openInvites(list);
    } catch (_) {
      /* офлайн ёки рухсат — жим */
    }
  }

  Future<void> _openInvites(List<TreeLinkInvite> list) async {
    final store = _store;
    if (store == null || list.isEmpty) return;
    if (list.length == 1) {
      await _openClaim(inviteId: list.first.id);
      return;
    }
    await showTreeLinkInvitesSheet(context, invites: list, onOpen: (inv) => _openClaim(inviteId: inv.id));
  }

  Future<void> _openClaim({String? inviteId, String? token}) async {
    final store = _store;
    if (store == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FamilyClaimScreen(api: store.api, inviteId: inviteId, token: token, onClaimed: store.refresh),
    ));
  }

  @override
  void dispose() {
    _personalSub?.cancel();
    if (_ownStore) _store?.dispose();
    super.dispose();
  }

  void _openAdd() {
    final store = _store;
    if (store == null) {
      familySnack(context, context.tr('rel_phone_verify'));
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FamilyAddScreen(store: store)));
  }

  void _openDirection(String side) {
    final store = _store!;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FamilyDirectionScreen(store: store, side: side, personal: () => _personal),
    ));
  }

  void _openGenerations() {
    final store = _store!;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FamilyGenerationsScreen(store: store, personal: () => _personal),
    ));
  }

  void _openHistory() {
    final store = _store!;
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TreeHistoryScreen(store: store)));
  }

  Future<void> _pasteLink() async {
    final token = await familyInputDialog<String>(
      context,
      dialogKey: 'famn_paste_dialog',
      fieldKey: 'famn_paste_field',
      confirmKey: 'famn_paste_open',
      title: context.tr('famn_paste_title'),
      hint: context.tr('famn_paste_hint'),
      confirmLabel: context.tr('famn_paste_open'),
      parse: (ctx, text) {
        final t = PendingTreeInvite.tokenFromText(text);
        return t == null ? (null, ctx.tr('famn_paste_invalid')) : (t, null);
      },
    );
    if (token != null && mounted) await _openClaim(token: token);
  }

  void _prepareBasket(RelativePerson p) =>
      openHolidayBasket(Navigator.of(context), birthday: true, gift: relativeGiftCheckout(p));

  @override
  Widget build(BuildContext context) {
    return AvaBubbleScope(
      module: AvaBubbleModules.relatives,
      child: Scaffold(
        backgroundColor: AvaLight.bg,
        appBar: familyAppBar(context, context.tr('rel_title'), actions: [
          if (_store != null)
            IconButton(
              key: const ValueKey('famn_history_btn'),
              tooltip: context.tr('famn_history'),
              icon: const Icon(Icons.history_rounded),
              onPressed: _openHistory,
            ),
        ]),
        body: _body(),
      ),
    );
  }

  Widget _body() {
    final phone = _phone;
    if (phone == null) return const Center(child: CircularProgressIndicator());
    final store = _store;
    if (store == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(context.tr('rel_phone_verify'), textAlign: TextAlign.center, style: FamilyStyle.secondary),
        ),
      );
    }
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final view = store.view;
        if (view == null) {
          if (store.error != null && !store.loading) {
            return LoadErrorView(error: store.error, onRetry: store.refresh);
          }
          return const Center(child: CircularProgressIndicator());
        }
        return Column(
          children: [
            Expanded(
              child: RefreshIndicator(
                onRefresh: store.refresh,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: _content(view, store),
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: AvaGuideSpot(
                  id: AvaGuideSpots.relAdd,
                  child: FamilyPrimaryButton(
                    key: const ValueKey('famn_add_btn'),
                    label: context.tr('famn_add'),
                    icon: Icons.add_rounded,
                    onPressed: _openAdd,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _content(FamilyView view, FamilyViewStore store) {
    final people = view.people;
    final self = view.self;
    final sides = [for (final s in kFamilySides) if (view.bySide(s).isNotEmpty) s];
    final deceased = {for (final r in view.rows) if (r.isDeceased) r.id};
    final upcoming = _birthdayBasket
        ? upcomingBirthdaysWithin([for (final p in _personal.values) if (!deceased.contains(p.id)) p])
        : const <RelativePerson>[];
    return [
      if (store.error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(context.tr('famn_offline_stale'),
              key: const ValueKey('famn_offline_stale'), style: FamilyStyle.secondary),
        ),
      if (_invites != null) _invitesBanner(),
      _selfCard(self, people.length),
      const SizedBox(height: 16),
      if (people.isEmpty) ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 8),
          child: Text(context.tr('famn_empty'),
              key: const ValueKey('famn_empty'), textAlign: TextAlign.center, style: FamilyStyle.secondary),
        ),
      ] else ...[
        AvaGuideSpot(
          id: AvaGuideSpots.relTabs,
          radius: 16,
          child: _directionsGrid(view, sides),
        ),
        const SizedBox(height: 16),
        AvaGuideSpot(
          id: AvaGuideSpots.relEvent,
          radius: 16,
          child: _rowTile(
            key: 'famn_open_tree',
            icon: Icons.account_tree_outlined,
            title: context.tr('famn_view_tree'),
            subtitle: context.tr('famn_view_tree_sub'),
            onTap: _openGenerations,
          ),
        ),
        if (_features?.messages == true) ...[
          const SizedBox(height: 12),
          _rowTile(
            key: 'fam_msg_open',
            icon: Icons.forum_outlined,
            title: context.tr('fam_msg_title'),
            subtitle: context.tr('fam_msg_entry_sub'),
            onTap: () => _openMessages(),
          ),
        ],
      ],
      if (upcoming.isNotEmpty) ...[
        const SizedBox(height: 16),
        RelativeUpcomingBirthdays(
          people: upcoming,
          onPrepare: _prepareBasket,
          avatar: (p) => FamilyAvatar(person: FamilyPersonInfo(id: p.id, name: p.fullName, photoUrl: p.photoUrl), size: 40),
        ),
      ],
      const SizedBox(height: 8),
      Align(
        child: TextButton.icon(
          key: const ValueKey('famn_paste_link'),
          onPressed: _pasteLink,
          icon: const Icon(Icons.link_rounded, size: 18),
          label: Text(context.tr('famn_paste_link')),
        ),
      ),
    ];
  }

  Widget _invitesBanner() => StreamBuilder<List<TreeLinkInvite>>(
        stream: _invites,
        builder: (context, snap) {
          final list = snap.data ?? const <TreeLinkInvite>[];
          if (list.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Material(
              color: AvaLight.brandSoft,
              borderRadius: BorderRadius.circular(FamilyStyle.radius),
              child: InkWell(
                key: const ValueKey('famn_invites_banner'),
                borderRadius: BorderRadius.circular(FamilyStyle.radius),
                onTap: () => _openInvites(list),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      const Icon(Icons.mail_outline_rounded, color: AvaLight.brandText),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          context.tr('famn_invites_banner').replaceAll('{count}', '${list.length}'),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AvaLight.ink),
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, color: AvaLight.ink2),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );

  Widget _selfCard(FamilyRow? self, int count) {
    final me = self ?? const FamilyRow(id: '', code: 'self', side: 'close', group: 'self');
    return Container(
      key: const ValueKey('famn_self_card'),
      decoration: FamilyStyle.card(),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          FamilyAvatar(person: me, size: 56),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (me.hasName)
                  Text(me.name.trim(),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AvaLight.ink)),
                const SizedBox(height: 4),
                Text(context.tr('famn_my_network').replaceAll('{count}', '$count'), style: FamilyStyle.secondary),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _directionsGrid(FamilyView view, List<String> sides) {
    return LayoutBuilder(builder: (context, c) {
      final w = (c.maxWidth - 12) / 2;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final s in sides) SizedBox(width: w, child: _directionCard(s, view.bySide(s).length)),
        ],
      );
    });
  }

  Widget _directionCard(String side, int count) {
    final (bg, fg) = FamilyStyle.colorsFor(side);
    return Material(
      color: AvaLight.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FamilyStyle.radius),
        side: const BorderSide(color: AvaLight.line),
      ),
      child: InkWell(
        key: ValueKey('famn_dir_$side'),
        borderRadius: BorderRadius.circular(FamilyStyle.radius),
        onTap: () => _openDirection(side),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 132),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(radius: 18, backgroundColor: bg, child: Icon(FamilyStyle.sideIcon(side), size: 20, color: fg)),
                const SizedBox(height: 8),
                Text(KinshipL10n.side(context, side),
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, height: 1.3, color: AvaLight.ink)),
                const SizedBox(height: 12),
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: '$count', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: AvaLight.ink)),
                    TextSpan(text: ' ${context.tr('famn_people_unit')}', style: FamilyStyle.secondary),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _rowTile({
    required String key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) =>
      Material(
        color: AvaLight.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FamilyStyle.radius),
          side: const BorderSide(color: AvaLight.line),
        ),
        child: InkWell(
          key: ValueKey(key),
          borderRadius: BorderRadius.circular(FamilyStyle.radius),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(icon, color: AvaLight.brandText),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AvaLight.ink)),
                        Text(subtitle, style: FamilyStyle.secondary),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: AvaLight.ink2),
                ],
              ),
            ),
          ),
        ),
      );
}
