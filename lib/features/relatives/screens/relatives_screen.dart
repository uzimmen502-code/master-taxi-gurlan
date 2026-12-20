import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/phone_launcher.dart';
import '../../../core/utils/user_error.dart';
import '../../../models/relative_event.dart';
import '../../../models/relative_person.dart';
import '../../../repositories/relatives_repository.dart';
import '../../../repositories/tree_repository.dart';
import '../../../models/tree_person.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules, AvaBubbleScope;
import '../../assistant/guide/ava_guide.dart';
import '../../circles/screens/circles_hub_screen.dart';
import '../services/relative_photo_storage.dart';
import '../services/relative_reminder_scheduler.dart';
import '../services/tree_export_handle.dart';
import '../services/tree_redirect_resolver.dart';
import '../services/tree_service.dart';
import '../l10n/relatives_l10n.dart';
import '../widgets/tree_link_invite_indicator.dart';
import '../widgets/tree_link_invites_sheet.dart';
import 'family_tree_screen.dart';
import 'relative_album_screen.dart';
import 'tree_history_screen.dart';
import 'relative_event_form_screen.dart';
import 'relative_form_screen.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/service_config_holder.dart';
import '../../supermarket/data/holiday_repository.dart';
import '../../supermarket/screens/sm_holiday_screen.dart' show openHolidayBasket;
import 'family_links_screen.dart';
import '../utils/relative_birthdays.dart';
import '../widgets/relative_upcoming_birthdays.dart';

/// 👨‍👩‍👧 Qarindoshlarim — shaxsiy ro'yxat + tug'ilgan kunlar.
class RelativesScreen extends StatefulWidget {
  const RelativesScreen({
    super.key,
    this.initialTabIndex = 0,
    this.openTreeInvites = false,
    this.openAddForm = false,
  });

  /// `ensureMyTree` (idempotent, server sinxroni) — ilova sessiyasida telefon uchun BIR MARTA (audit 12-07:
  /// har ochilishda callable chaqirilardi). Xato bo'lsa — keyingi ochilishda qayta.
  static final Set<String> _treeEnsured = <String>{};

  @visibleForTesting
  static void resetTreeEnsuredForTest() => _treeEnsured.clear();

  /// Sessiyada birinchi marta bo'lsa `true` (chaqirish kerak).
  @visibleForTesting
  static bool claimTreeEnsure(String phone) => _treeEnsured.add(phone);

  @visibleForTesting
  static void releaseTreeEnsure(String phone) => _treeEnsured.remove(phone);

  /// Бош саҳифа «Яқинларингиз туғилган кунини қўшинг» карточкасидан: телефон юклангач қўшиш формаси очилади
  /// (эга 2026-11-26).
  final bool openAddForm;

  /// 0 = Ro'yxat, 1 = Nasab daraxti, 2 = Sanalar.
  final int initialTabIndex;

  /// Push yoki birinchi kirishda ulash takliflari varaqasini ochish.
  final bool openTreeInvites;

  static const _accent = Color(0xFF6A4C93);

  @override
  State<RelativesScreen> createState() => _RelativesScreenState();
}

class _RelativesScreenState extends State<RelativesScreen>
    with SingleTickerProviderStateMixin {
  final _repo = RelativesRepository();
  final _treeRepo = TreeRepository();
  final _photo = RelativePhotoStorage();
  final _scheduler = RelativeReminderScheduler();
  final _exportHandle = TreeExportHandle();
  String? _phone;
  List<RelativePerson> _people = const [];

  /// Oqimlar state'da (audit 12-07): avval build() ichida yaratilardi — har tab almashishida (setState) listener
  /// qayta ochilib, spinner chiqar va butun TabBarView (nasab daraxti bilan) qayta yaratilardi.
  Stream<List<RelativePerson>>? _peopleStream;
  Stream<List<RelativeEvent>>? _eventsStream;
  String? _reminderSig;
  bool _deleting = false;
  bool _invitesPrompted = false;
  bool _addFormOpened = false;

  /// «Саватча тайёрлаш» тугмаси — туғилган кун саватчаси очиқ бўлсагина (эга 2026-11-26).
  bool _birthdayBasket = false;

  Future<void> _checkHoliday() async {
    final ok = await holidayAvailable(smOpenable: ServiceConfigHolder.isOpenable('supermarket'));
    final birthday = ok && (HolidayCatalogCache.cached?.occasions ?? const []).any((o) => o.isBirthday);
    if (mounted && birthday != _birthdayBasket) setState(() => _birthdayBasket = birthday);
  }

  void _prepareBasket(RelativePerson p) => openHolidayBasket(
        Navigator.of(context),
        birthday: true,
        gift: relativeGiftCheckout(p),
      );

  late final TabController _tab;

  /// Tartib: 0 = Ro'yxat, 1 = Nasab daraxti, 2 = Sanalar.
  static const int _treeTabIndex = 1;

  @override
  void initState() {
    super.initState();
    _tab = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 2),
    )
      ..addListener(() {
        // FAB faqat kerakli tabda ko'rinishi uchun qayta chizamiz.
        if (mounted) setState(() {});
        // Йўриқнома (эга 2026-12-20, G2): «Насаб дарахти» очилди — экспорт маслаҳати (бир марта).
        if (mounted && _tab.index == _treeTabIndex && !_tab.indexIsChanging) {
          avaGuideTip(context, AvaGuideSections.relatives, AvaGuideTriggers.relTree);
        }
      });
    _loadPhone();
    // Бўлим йўриқномаси (эга 2026-12-20, G2): ① уч кўриниш ② «Қариндош» ③ сана/учрашув қўшиш.
    avaGuideEnter(context, AvaGuideSections.relatives, actions: {AvaGuideActions.addRelative: _add});
  }

  @override
  void dispose() {
    _tab.dispose();
    _exportHandle.dispose();
    super.dispose();
  }

  Future<void> _loadPhone() async {
    final prefs = await SharedPreferences.getInstance();
    final phone = canonicalPhoneId(prefs.getString('user_phone') ?? '');
    if (mounted) {
      setState(() {
        _phone = phone;
        if (phone.isNotEmpty) _peopleStream = _repo.watchPeople(phone);
      });
    }
    unawaited(_checkHoliday());
    // Bosh sahifadagi «Яқинларингиз туғилган кунини қўшинг» kartochkasidan kelganda (openAddForm, ega 2026-11-26)
    // forma ataylab ochiladi — xizmatlar ro'yxatidagi «Менинг яқинларим» (openAddForm=false) uni ochmaydi.
    if (widget.openAddForm && !_addFormOpened && phone.length >= 12) {
      _addFormOpened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _add();
      });
    }
    // Faza 1: global nasab grafiga komponent + migratsiya (idempotent,
    // fonda — UI'ga ta'sir qilmaydi). Sessiyada bir marta.
    if (phone.length >= 12) {
      if (RelativesScreen.claimTreeEnsure(phone)) {
        unawaited(TreeService.ensureMyTree().catchError((Object e) {
          debugPrint('[Relatives] ENSURE_MY_TREE_FAILED: $e');
          RelativesScreen.releaseTreeEnsure(phone);
          return <String, dynamic>{};
        }));
      }
      _maybePromptTreeInvites(phone);
    }
  }

  Future<void> _maybePromptTreeInvites(String phone) async {
    // Фақат push орқали келganda авто-очиш; ҳар сафар очиш — ортиқча шовқин.
    if (!widget.openTreeInvites || _invitesPrompted) return;
    _invitesPrompted = true;
    try {
      final invites = await _treeRepo.watchIncomingInvites(phone).first;
      if (!mounted || invites.isEmpty) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_tab.index != _treeTabIndex) {
          _tab.animateTo(_treeTabIndex);
        }
        showTreeLinkInvitesSheet(context, phone);
      });
    } catch (_) {
      /* offline yoki ruxsat — jimgina o'tkazamiz */
    }
  }

  Future<List<RelativePerson>> _loadLinkCandidates({String? excludeId}) async {
    final phone = _phone;
    if (phone == null || phone.length < 12) return _people;
    try {
      final meta = await _treeRepo.watchMyTreeMeta(phone).first;
      final comp = meta.componentId.isEmpty
          ? const <TreePerson>[]
          : await _treeRepo.watchComponent(meta.componentId).first;
      final redirects = await _treeRepo.fetchRedirectsForIds(
        TreeRepository.collectTreeRelatedIds(_people, comp),
      );
      return buildLinkCandidates(
        personal: _people,
        component: comp,
        redirects: redirects,
        excludeId: excludeId,
      );
    } catch (_) {
      return _people;
    }
  }

  /// Форма ДАРҲОЛ очилади (эга 2026-12-15, 3-тўлқин): аввал компонент + redirect'лар тармоқдан келгунча
  /// кутиларди. Бошида маҳаллий рўйхат, тўлиқ насаб номзодлари форма ичида юкланади.
  List<RelativePerson> _localLinkCandidates({String? excludeId}) =>
      buildLinkCandidates(
        personal: _people,
        component: const [],
        redirects: const {},
        excludeId: excludeId,
      );

  Future<void> _add() async {
    final phone = _phone;
    if (phone == null || phone.length < 12) {
      _snack(context.tr('rel_phone_verify'));
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RelativeFormScreen(
          userId: phone,
          allPeople: _localLinkCandidates(),
          loadLinkCandidates: _loadLinkCandidates,
        ),
      ),
    );
  }

  Future<void> _edit(RelativePerson p) async {
    final phone = _phone!;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RelativeFormScreen(
          userId: phone,
          existing: p,
          allPeople: _localLinkCandidates(excludeId: p.id),
          loadLinkCandidates: () => _loadLinkCandidates(excludeId: p.id),
        ),
      ),
    );
  }

  /// Nasab daraxtidan o'z qarindoshini id bo'yicha tahrirlash.
  void _editById(String nodeId) {
    final match = _people.where((p) => p.id == nodeId);
    if (match.isEmpty) return;
    _edit(match.first);
  }

  void _openHistory(String phone) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TreeHistoryScreen(userId: phone)),
    );
  }

  Future<void> _addEvent() async {
    final phone = _phone;
    if (phone == null || phone.length < 12) {
      _snack(context.tr('rel_phone_verify'));
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            RelativeEventFormScreen(userId: phone, allPeople: _people),
      ),
    );
  }

  Future<void> _editEvent(RelativeEvent e) async {
    final phone = _phone!;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RelativeEventFormScreen(
            userId: phone, existing: e, allPeople: _people),
      ),
    );
  }

  Future<void> _openAlbum(RelativePerson p) async {
    final phone = _phone!;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RelativeAlbumScreen(userId: phone, person: p),
      ),
    );
  }

  Future<bool> _ensureFirestoreAuth(String ownerPhone) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      _snack(context.tr('rel_session_expired'));
      return false;
    }
    try {
      await user.getIdToken(true);
      final claims = await user.getIdTokenResult();
      final tokenPhone =
          canonicalPhoneId(claims.claims?['phone_number'] as String? ?? '');
      if (tokenPhone.length >= 12 &&
          !phonesMatch(tokenPhone, ownerPhone)) {
        _snack(context.tr('rel_session_phone_mismatch'));
        return false;
      }
      return true;
    } catch (_) {
      _snack(context.tr('rel_session_refresh_failed'));
      return false;
    }
  }

  String _deleteErrorMessage(Object e) {
    if (e is FirebaseException) {
      return switch (e.code) {
        'permission-denied' => context.tr('rel_delete_denied'),
        'unavailable' => context.tr('rel_delete_offline'),
        _ => userErrorMessage(context, e, fallbackKey: 'rel_fix_delete_failed'),
      };
    }
    return userErrorMessage(context, e, fallbackKey: 'rel_fix_delete_failed');
  }

  Future<void> _delete(RelativePerson p) async {
    if (p.isSelf) {
      _snack(context.tr('rel_delete_self_forbidden'));
      return;
    }
    if (_deleting) return;
    final phone = _phone;
    if (phone == null || phone.length < 12) {
      _snack(context.tr('rel_phone_verify'));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('delete')),
        content: Text(RelativesL10n.trParams(
            ctx, 'rel_delete_confirm_body', {'name': p.fullName})),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.tr('no'))),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: Text(ctx.tr('rel_delete_i_confirm')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (!await _ensureFirestoreAuth(phone)) return;

    setState(() => _deleting = true);
    try {
      await _repo.deletePerson(phone, p.id);
      if (p.photoUrl.isNotEmpty) await _photo.deleteByUrl(p.photoUrl);
      if (mounted) {
        _snack(RelativesL10n.trParams(
            context, 'rel_deleted', {'name': p.fullName}));
      }
    } catch (e) {
      if (mounted) _snack(_deleteErrorMessage(e));
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    final phone = _phone;
    return AvaBubbleScope(module: AvaBubbleModules.relatives, child: Scaffold(
      backgroundColor: const Color(0xFFF5F4F8),
      appBar: AppBar(
        title: Text(context.tr('rel_title')),
        backgroundColor: RelativesScreen._accent,
        foregroundColor: Colors.white,
        actions: [
          if (phone != null)
            TreeLinkInviteIconButton(
              userId: phone,
              onTap: () => showTreeLinkInvitesSheet(context, phone),
            ),
          IconButton(
            key: const ValueKey('rel_family_links'),
            tooltip: context.tr('fam_title'),
            icon: const Icon(Icons.family_restroom_rounded),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FamilyLinksScreen())),
          ),
          IconButton(
            tooltip: context.tr('rel_tooltip_circles'),
            icon: const Icon(Icons.groups_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CirclesHubScreen()),
            ),
          ),
          if (_tab.index == _treeTabIndex)
            ListenableBuilder(
              listenable: _exportHandle,
              builder: (context, _) {
                final disabled =
                    !_exportHandle.canExport || _exportHandle.busy;
                return PopupMenuButton<String>(
                  tooltip: context.tr('rel_tree_export_label'),
                  enabled: !disabled,
                  icon: _exportHandle.busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.ios_share),
                  onSelected: (value) {
                    switch (value) {
                      case 'gedcom':
                        unawaited(_exportHandle.exportGedcom());
                        break;
                      case 'png':
                        unawaited(_exportHandle.exportPng());
                        break;
                      case 'pdf':
                        unawaited(_exportHandle.exportPdf());
                        break;
                    }
                  },
                  itemBuilder: (ctx) => [
                    PopupMenuItem(
                      value: 'gedcom',
                      child: Text(ctx.tr('rel_tree_export_gedcom')),
                    ),
                    PopupMenuItem(
                      value: 'png',
                      child: Text(ctx.tr('rel_tree_export_image')),
                    ),
                    PopupMenuItem(
                      value: 'pdf',
                      child: Text(ctx.tr('rel_tree_export_pdf')),
                    ),
                  ],
                );
              },
            ),
          IconButton(
            tooltip: context.tr('rel_tooltip_history'),
            icon: const Icon(Icons.history),
            onPressed: phone == null ? null : () => _openHistory(phone),
          ),
          AvaGuideSpot(
            id: AvaGuideSpots.relEvent,
            radius: 24,
            child: IconButton(
              tooltip: context.tr('rel_tooltip_add_event'),
              icon: const Icon(Icons.event_available_outlined),
              onPressed: _addEvent,
            ),
          ),
        ],
        bottom: _guideTabs(TabBar(
          controller: _tab,
          isScrollable: true,
          indicatorColor: Colors.white,
          indicatorWeight: 3,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white.withValues(alpha: 0.7),
          labelStyle:
              const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500),
          tabs: [
            Tab(text: context.tr('rel_tab_list')),
            if (phone == null)
              Tab(text: context.tr('rel_tab_tree'))
            else
              Tab(
                child: TreeLinkInviteCount(
                  userId: phone,
                  builder: (_, count) =>
                      treeLinkInviteTabLabel(
                          context.tr('rel_tab_tree'), count),
                ),
              ),
            Tab(text: context.tr('rel_tab_dates')),
          ],
        )),
      ),
      // FAB ("Қариндош") nasab daraxti tabida ko'rinmaydi — daraxt ro'yxatdan
      // quriladi, bu yerda qo'shish chalkashtiradi.
      floatingActionButton: _tab.index == _treeTabIndex
          ? null
          : AvaGuideSpot(
              id: AvaGuideSpots.relAdd,
              child: FloatingActionButton.extended(
                backgroundColor: RelativesScreen._accent,
                foregroundColor: Colors.white,
                onPressed: _add,
                icon: const Icon(Icons.person_add_alt),
                label: Text(context.tr('rel_fab_add')),
              ),
            ),
      body: phone == null
          ? const Center(child: CircularProgressIndicator())
          // Telefonsiz (kirmagan) foydalanuvchi: `doc('')` build ichida
          // ArgumentError tashlardi (Crashlytics 2889e1c0, fatal).
          : phone.isEmpty
          ? _empty(context.tr('rel_phone_verify'))
          : StreamBuilder<List<RelativePerson>>(
              stream: _peopleStream,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final people = snap.data ?? const <RelativePerson>[];
                _people = people;
                return TabBarView(
                  controller: _tab,
                  physics: _tab.index == _treeTabIndex
                      ? const NeverScrollableScrollPhysics()
                      : null,
                  children: [
                    _listTab(people),
                    FamilyTreeScreen(
                      userId: phone,
                      onEditOwnNode: _editById,
                      exportHandle: _exportHandle,
                    ),
                    _datesTab(people),
                  ],
                );
              },
            ),
    ));
  }

  /// Йўриқнома ① — уч таб ёритилади (AppBar.bottom учун ўлчам сақланади).
  PreferredSizeWidget _guideTabs(TabBar bar) => PreferredSize(
        preferredSize: bar.preferredSize,
        child: AvaGuideSpot(id: AvaGuideSpots.relTabs, radius: 8, child: bar),
      );

  Widget _listTab(List<RelativePerson> people) {
    if (people.isEmpty) {
      avaGuideTip(context, AvaGuideSections.relatives, AvaGuideTriggers.relEmpty,
          actions: {AvaGuideActions.addRelative: _add});
      return _empty(context.tr('rel_empty_list'));
    }
    final sorted = [...people]
      ..sort((a, b) {
        if (a.isSelf != b.isSelf) return a.isSelf ? -1 : 1;
        return a.fullName.compareTo(b.fullName);
      });
    final upcoming = _birthdayBasket ? upcomingBirthdaysWithin(people) : const <RelativePerson>[];
    final head = upcoming.isEmpty ? 0 : 1;
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
      itemCount: sorted.length + head,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, i) => i < head
          ? RelativeUpcomingBirthdays(people: upcoming, onPrepare: _prepareBasket, avatar: _avatar)
          : _personTile(sorted[i - head]),
    );
  }

  Widget _personTile(RelativePerson p) {
    final sub = [
      if (p.isSelf) context.tr('rel_me'),
      if (p.relationDegree.isNotEmpty && !p.isSelf) p.relationDegree,
      RelativesL10n.sideLabel(context, p.side),
      if (p.age != null)
        RelativesL10n.trParams(
            context, 'rel_age_years', {'count': '${p.age}'}),
    ].where((s) => s.isNotEmpty).join(' · ');
    return ListTile(
      leading: _avatar(p),
      title: Text(p.fullName, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: sub.isEmpty ? null : Text(sub),
      onTap: () => _edit(p),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (p.phone.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.call, color: AvaLight.ok),
              onPressed: () => callPhone(p.phone),
            ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'album') _openAlbum(p);
              if (v == 'edit') _edit(p);
              if (v == 'delete') _delete(p);
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'album', child: Text(context.tr('rel_menu_album'))),
              PopupMenuItem(
                  value: 'edit', child: Text(context.tr('edit'))),
              if (!p.isSelf)
                PopupMenuItem(
                    value: 'delete', child: Text(context.tr('delete'))),
            ],
          ),
        ],
      ),
    );
  }

  /// 📅 Туғилган кунлар (авто) + махсус саналар — бирлашган, кун бўйича тартибли.
  Widget _datesTab(List<RelativePerson> people) {
    final phone = _phone;
    if (phone == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return StreamBuilder<List<RelativeEvent>>(
      stream: _eventsStream ??= _repo.watchEvents(phone),
      builder: (context, snap) {
        final events = _repo.upcomingEvents(snap.data ?? const []);
        _syncReminders(people, events);
        final items = _buildReminders(people, events)
          ..sort((a, b) => a.days.compareTo(b.days));
        if (items.isEmpty) {
          avaGuideTip(context, AvaGuideSections.relatives, AvaGuideTriggers.relDatesEmpty);
          return _empty(context.tr('rel_empty_dates'));
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
          itemCount: items.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (_, i) => _reminderTile(items[i]),
        );
      },
    );
  }

  /// OS eslatmalarini (qayta) rejalashtirish — faqat ma'lumot o'zgarganda.
  void _syncReminders(
      List<RelativePerson> people, List<RelativeEvent> events) {
    final sig = [
      ...people
          .where((p) => p.birthDate != null)
          .map((p) => 'b${p.id}:${p.daysUntilBirthday}'),
      ...events.map((e) => 'e${e.id}:${e.daysUntil}'),
    ].join('|');
    if (sig == _reminderSig) return;
    _reminderSig = sig;
    unawaited(_scheduler.sync(
      people: people,
      events: events,
      // Matnlar hozir (kontekst tirik paytda) tarjima qilinadi.
      tomorrowTemplate: context.tr('rel_fix_remind_tomorrow'),
      birthdayBodyTemplate: context.tr('rel_fix_remind_birthday_body'),
      importantDateBody: context.tr('rel_fix_remind_important'),
    ));
  }

  List<_Reminder> _buildReminders(
      List<RelativePerson> people, List<RelativeEvent> events) {
    final byId = {for (final p in people) p.id: p};
    final out = <_Reminder>[];

    for (final p in people) {
      final days = p.daysUntilBirthday;
      if (days == null) continue;
      final nb = p.nextBirthday;
      final turning = (p.age ?? 0) + (days == 0 ? 0 : 1);
      out.add(_Reminder(
        days: days,
        leading: _avatar(p),
        title: '🎂 ${p.fullName}',
        subtitle: nb == null
            ? ''
            : RelativesL10n.trParams(context, 'rel_birthday_subtitle', {
                'date': _fmtDay(nb),
                'age': '$turning',
              }),
        onTap: () => _edit(p),
      ));
    }

    for (final e in events) {
      final names = e.personIds
          .map((id) => byId[id]?.fullName)
          .whereType<String>()
          .join(', ');
      final sub = [
        _fmtDay(e.nextOccurrence),
        if (e.repeatYearly) context.tr('rel_every_year'),
        if (e.place.isNotEmpty) e.place,
        if (names.isNotEmpty) names,
      ].join(' · ');
      out.add(_Reminder(
        days: e.daysUntil,
        leading: CircleAvatar(
          backgroundColor: RelativesScreen._accent.withValues(alpha: 0.15),
          child: Text(e.type.emoji, style: const TextStyle(fontSize: 18)),
        ),
        title: e.title,
        subtitle: sub,
        onTap: () => _editEvent(e),
      ));
    }
    return out;
  }

  Widget _reminderTile(_Reminder r) {
    return ListTile(
      leading: r.leading,
      title:
          Text(r.title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: r.subtitle.isEmpty ? null : Text(r.subtitle),
      trailing: _daysBadge(r.days),
      onTap: r.onTap,
    );
  }

  Widget _daysBadge(int days) {
    final label = days == 0
        ? context.tr('rel_today')
        : RelativesL10n.trParams(
            context, 'rel_days_left', {'count': '$days'});
    final color = days == 0
        ? Colors.red
        : (days <= 7 ? Colors.orange : RelativesScreen._accent);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(label,
          style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12)),
    );
  }

  Widget _avatar(RelativePerson p) {
    return CircleAvatar(
      backgroundColor: RelativesScreen._accent.withValues(alpha: 0.15),
      backgroundImage: p.photoUrl.isNotEmpty ? NetworkImage(p.photoUrl) : null,
      child: p.photoUrl.isEmpty
          ? Text(
              p.fullName.isNotEmpty
                  ? p.fullName.characters.first.toUpperCase()
                  : '?',
              style: const TextStyle(
                  color: RelativesScreen._accent, fontWeight: FontWeight.bold),
            )
          : null,
    );
  }

  Widget _empty(String text) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('👨‍👩‍👧', style: TextStyle(fontSize: 48)),
            const SizedBox(height: 12),
            Text(text,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade600)),
          ],
        ),
      ),
    );
  }

  String _fmtDay(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}.${two(t.month)}';
  }
}

/// "Саналар" табидаги бирлашган элемент (туғилган кун ёки махсус сана).
class _Reminder {
  _Reminder({
    required this.days,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final int days;
  final Widget leading;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
}
