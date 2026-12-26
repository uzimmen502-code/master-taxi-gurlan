import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../agent/ava_agent_runtime.dart';
import '../agent/ava_ai_contract.dart' show AvaTarget;
import '../digest/ava_digest_hub.dart' show AvaDigestHub;
import '../digest/ava_digest_model.dart' show AvaDigestAction;
import '../floating/ava_bubble_messages.dart';
import '../guide/ava_guide.dart';
import '../tour/ava_tour_model.dart' show AvaTourPersona;
import 'ava_usage.dart';

// Робот «илова имкониятлари» хабарлари (эга 2026-12-26: «Робот фойдаланувчи иловага кирганида унинг қизиқишлари,
// яшаш ҳудуди, аввалги қидирувлари ва фаолиятига қараб қисқача Илова Имкониятлари ва улардан фойдаланишга мос
// хабарлар бериб турсин»; ечим — эга «маъқул, жорий қил»: хабарлар рўйхати илованинг ИЧИДА, навбат ТЕЛЕФОНДА
// тузилади, сервер бу ишда қатнашмайди — қўшимча Firestore ўқиши ҳам, Cloud Function чақируви ҳам ЙЎҚ).
//
// Манбалар (ҳаммаси қурилмада / илова аллақачон билган ҳолат):
//  * яшаш ҳудуди — бўлим модули шу ҳудудда очиқми ([AvaGuideHub.sectionFor] → `ServiceConfigHolder`);
//  * фаолият — бўлим очилишлари ҳисоби ([AvaUsageStore]);
//  * қизиқиш — тур якунидаги танлов ([AvaTourPersona], қурилмада);
//  * қидирувлар — мавжуд «қидирувингизга мос нарх» хабари ([AvaBubbleMessageKind.searchMatch]) ўз ҳолида.
//
// 1-босқич матнлари — ЯНГИ МАТН ЙЎҚ: бўлим таништирувининг эга тасдиқлаган савол-сарлавҳаси
// ([AvaGuideSection.titleKey], 2026-12-20) ва мавжуд «Кўриш →» тугмаси. Эга ўз хабарлар рўйхатини берганда — шу
// каталогга қўшилади.

/// Кўрсатилган имконият хабари шунча кун қайта чиқмайди (PROPOSED — эга ўзгартириши мумкин).
const kAvaTipRestDays = 7;

/// Бўлим шунча кун очилмаган бўлса — «унутилган», яна эслатилади (PROPOSED — эга ўзгартириши мумкин).
const kAvaTipForgottenDays = 30;

/// Битта имконият: [section] — бўлим ([AvaGuideSections]; матн — унинг таништирув сарлавҳаси), [action] — «Кўриш →»
/// очадиган МАВЖУД йўл (навигатор нишони ёки бош саҳифа йўли — дарвоза ва телефон текшируви ўша ерда),
/// [personas] — қайси қизиқишга яқин (фақат ТАРТИБга таъсир қилади; мосликка эмас).
@immutable
class AvaTipSpec {
  const AvaTipSpec(this.section, this.action, [this.personas = const {}]);

  final String section;
  final AvaDigestAction action;
  final Set<AvaTourPersona> personas;

  String get id => 'tip:$section';
}

const _save = AvaTourPersona.save;
const _sell = AvaTourPersona.sell;
const _job = AvaTourPersona.job;
const _biz = AvaTourPersona.biz;
const _car = AvaTourPersona.car;
const _cust = AvaTourPersona.cust;

/// Каталог — тартиби сукут устунлиги. Фақат БИР МАЪНОЛИ мавжуд нишони бор бўлимлар: 6 тоифали бозор (қайси
/// бозор — номаълум), «Реклама маркази», «Барча хизматлар» (навигатор нишони йўқ) ва «Суғурта» (очилиши сервер
/// босқичига боғлиқ — олдиндан билиб бўлмайди) ҳозирча йўқ. Қизиқиш ↔ бўлим мослиги — PROPOSED.
const kAvaTips = <AvaTipSpec>[
  AvaTipSpec(AvaGuideSections.supermarket, AvaDigestAction.nav('supermarket.home'), {_save}),
  AvaTipSpec(AvaGuideSections.mixed, AvaDigestAction.nav('aralash.home'), {_save, _sell}),
  AvaTipSpec(AvaGuideSections.realty, AvaDigestAction.nav('realty.home')),
  AvaTipSpec(AvaGuideSections.vacancies, AvaDigestAction.nav('vacancies.home'), {_job}),
  AvaTipSpec(AvaGuideSections.services, AvaDigestAction.nav('jobs.home', {'kind': 'service'}), {_job, _cust}),
  AvaTipSpec(AvaGuideSections.ads, AvaDigestAction.nav('jobs.home', {'kind': 'ad'}), {_cust}),
  AvaTipSpec(AvaGuideSections.avagram, AvaDigestAction.nav('tv_market.home'), {_sell, _cust}),
  AvaTipSpec(AvaGuideSections.wholesale, AvaDigestAction.nav('wholesale.home'), {_save, _biz}),
  AvaTipSpec(AvaGuideSections.gold, AvaDigestAction.nav('gold.view')),
  AvaTipSpec(AvaGuideSections.china, AvaDigestAction.nav('china.home'), {_save}),
  AvaTipSpec(AvaGuideSections.factories, AvaDigestAction.nav('factories.home'), {_biz}),
  AvaTipSpec(AvaGuideSections.businessMap, AvaDigestAction.screen('business_map'), {_biz}),
  AvaTipSpec(AvaGuideSections.tutors, AvaDigestAction.nav('tutors.home'), {_job}),
  AvaTipSpec(AvaGuideSections.restaurants, AvaDigestAction.nav('restaurants.list')),
  AvaTipSpec(AvaGuideSections.intercity, AvaDigestAction.nav('intercity.search'), {_car}),
  AvaTipSpec(AvaGuideSections.localTaxi, AvaDigestAction.nav('local_taxi.home'), {_car}),
  AvaTipSpec(AvaGuideSections.marshrut, AvaDigestAction.nav('marshrut.home'), {_car}),
  AvaTipSpec(AvaGuideSections.yukLocal, AvaDigestAction.nav('yuk_local.home'), {_car}),
  AvaTipSpec(AvaGuideSections.yukIntercity, AvaDigestAction.nav('yuk_intercity.home'), {_car}),
  AvaTipSpec(AvaGuideSections.ev, AvaDigestAction.nav('ev.map'), {_car}),
  AvaTipSpec(AvaGuideSections.relatives, AvaDigestAction.nav('relatives.home')),
  AvaTipSpec(AvaGuideSections.wallet, AvaDigestAction.nav('wallet.home')),
];

/// Навбат (соф): шу ҳудудда очиладиган ([available]), фойдаланувчи ҲАЛИ ОЧМАГАН ёки [kAvaTipForgottenDays] кундан
/// бери очмаган бўлимлар; охирги [kAvaTipRestDays] кунда кўрсатилгани — йўқ. Тартиб: қизиқишга ([persona]) яқини →
/// ҳеч кўрсатилмагани → ҳеч очилмагани → каталог тартиби.
/// [usage] — бўлим очилишлари, [seen] — хабар id → охирги кўрсатилган кун, [today] — [avaTashkentDay].
List<AvaTipSpec> avaTipQueue({
  required Map<String, AvaSectionUse> usage,
  required Map<String, int> seen,
  required int today,
  required bool Function(AvaTipSpec tip) available,
  AvaTourPersona? persona,
  List<AvaTipSpec> catalog = kAvaTips,
}) {
  final rows = <({AvaTipSpec tip, int interest, int shown, int opened, int index})>[];
  for (var i = 0; i < catalog.length; i++) {
    final t = catalog[i];
    final use = usage[t.section];
    final fresh = use == null || use.count <= 0;
    // Қурилма санаси орқага сурилган бўлса (фарқ манфий) — «унутилган» эмас.
    if (!fresh && today - use.lastDay < kAvaTipForgottenDays) continue;
    final s = seen[t.id];
    // Келажакдаги сана (қурилма соати нотўғри бўлган) — кўрсатилмаган деб олинади, акс ҳолда хабар узоқ вақт чиқмасди.
    final never = s == null || s > today;
    if (!never && today - s < kAvaTipRestDays) continue;
    if (!available(t)) continue;
    rows.add((
      tip: t,
      interest: persona != null && t.personas.contains(persona) ? 0 : 1,
      shown: never ? 0 : 1,
      opened: fresh ? 0 : 1,
      index: i,
    ));
  }
  rows.sort((a, b) {
    for (final d in [a.interest - b.interest, a.shown - b.shown, a.opened - b.opened]) {
      if (d != 0) return d;
    }
    return a.index - b.index;
  });
  return [for (final r in rows) r.tip];
}

/// Кўрсатилган имконият хабарлари (id → охирги кўрсатилган Тошкент куни) — ФАҚАТ қурилмада.
class AvaTipStore {
  const AvaTipStore();

  static const kKey = 'ava_tips_seen_v1';

  static Map<String, int> decode(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return const {};
      return {
        for (final e in j.entries)
          if (e.key is String && e.value is int) e.key as String: e.value as int,
      };
    } catch (e) {
      debugPrint('[AvaTips] DECODE_FAILED: $e');
      return const {};
    }
  }

  Future<Map<String, int>> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return decode(p.getString(kKey));
    } catch (e) {
      debugPrint('[AvaTips] PREFS_READ_FAILED: $e');
      return const {};
    }
  }

  /// Хабар кўрсатилди. Каталогда йўқ эски id'лар тозаланади (рўйхат ўсиб кетмайди).
  Future<void> shown(String id, DateTime now) async {
    try {
      final p = await SharedPreferences.getInstance();
      final known = {for (final t in kAvaTips) t.id};
      final m = {
        for (final e in decode(p.getString(kKey)).entries)
          if (known.contains(e.key)) e.key: e.value,
      };
      m[id] = avaTashkentDay(now);
      await p.setString(kKey, jsonEncode(m));
    } catch (e) {
      debugPrint('[AvaTips] PREFS_WRITE_FAILED: $e');
    }
  }
}

/// Хабар шу фойдаланувчига очиладими: бўлим модули шу ҳудудда очиқ, таништирув сарлавҳаси бор, амал шу ҳудудда
/// мавжуд ([AvaDigestHub.available] — бош саҳифа дарвозалари) ва навигатор нишонни танийди.
bool avaTipAvailable(AvaTipSpec t) {
  final s = AvaGuideHub.instance.sectionFor(t.section);
  if (s == null || s.titleKey.isEmpty) return false;
  if (!(AvaDigestHub.available?.call(t.action) ?? true)) return false;
  return t.action.kind != 'nav' || AvaAgentRuntime.navigator.canHandle(AvaTarget(t.action.id, t.action.params));
}

/// Имконият хабарлари манбалари (тестда алмаштирилади). Ҳаммаси қурилмада — тармоқ йўқ.
class AvaTipSources {
  const AvaTipSources({
    required this.usage,
    required this.seen,
    required this.markShown,
    required this.persona,
    required this.available,
    required this.now,
    this.titleKey = _titleKey,
    this.catalog = kAvaTips,
  });

  static final production = AvaTipSources(
    usage: const AvaUsageStore().load,
    seen: const AvaTipStore().load,
    markShown: const AvaTipStore().shown,
    persona: () => AvaDigestHub.persona(),
    available: avaTipAvailable,
    now: DateTime.now,
  );

  final Future<Map<String, AvaSectionUse>> Function() usage;
  final Future<Map<String, int>> Function() seen;
  final Future<void> Function(String id, DateTime now) markShown;
  final Future<AvaTourPersona?> Function() persona;
  final bool Function(AvaTipSpec tip) available;
  final DateTime Function() now;

  /// Бўлимнинг матн калити (сукут — таништирув сарлавҳаси).
  final String Function(String section) titleKey;
  final List<AvaTipSpec> catalog;

  static String _titleKey(String section) => kAvaGuideSections[section]?.titleKey ?? '';

  /// Шу очилиш учун навбат — робот хабарлари ([AvaBubbleMessageKind.tip]). Хато — бўш рўйхат (робот тўхтамайди).
  Future<List<AvaBubbleMessage>> load(String lang) async {
    try {
      final r = await Future.wait<Object?>([usage(), seen(), persona()]);
      final queue = avaTipQueue(
        usage: r[0]! as Map<String, AvaSectionUse>,
        seen: r[1]! as Map<String, int>,
        today: avaTashkentDay(now()),
        available: (t) => titleKey(t.section).isNotEmpty && available(t),
        persona: r[2] as AvaTourPersona?,
        catalog: catalog,
      );
      debugPrint('[AvaTips] queue count=${queue.length} first=${queue.isEmpty ? '-' : queue.first.section}');
      return [
        for (final t in queue)
          AvaBubbleMessage(
            kind: AvaBubbleMessageKind.tip,
            id: t.id,
            target: AvaBubbleMessageTarget.action,
            targetId: t.section,
            action: t.action,
            text: (c) => c.tr(titleKey(t.section)),
            onShown: () => markShown(t.id, now()),
          ),
      ];
    } catch (e) {
      debugPrint('[AvaTips] TIP_QUEUE_FAILED: $e');
      return const [];
    }
  }
}
