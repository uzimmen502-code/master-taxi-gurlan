import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Иловани жонли таништириш (тур) — эга дизайни 2026-12-15 (прототип `ava_ai_7kun.html`, тасдиқланган), ўзгариш
/// 2026-12-17: ⑦ қадам — эркин AI саволи эмас (ёпилади), робот тугмалари.
///
/// Оқим: саломлашиш → «AVA'дан нима кутасиз?» (PROPOSED) → бош экраннинг ҲАҚИҚИЙ бўлимлари бўйича қадамлар →
/// якун. Матнлар олдиндан ёзилган, 3 тилда; AI модели чақирилмайди. Бу файл — соф мантиқ (тест учун); кўриниши —
/// `ava_tour_overlay.dart`, бош экранга уланиши — `home_screen.dart`.

/// Қадамлар — бош экран тартибида.
enum AvaTourStepId { wallet, supermarket, markets, services, transport, plus, robot }

/// Қадам матн калитлари ва амали.
@immutable
class AvaTourStepSpec {
  const AvaTourStepSpec({
    required this.id,
    required this.titleKey,
    required this.bodyKey,
    required this.subKey,
    this.ctaKey,
    this.registeredOnly = false,
  });

  final AvaTourStepId id;
  final String titleKey;
  final String bodyKey;
  final String subKey;

  /// Амал тугмаси (мавжуд экранни очади, тур тугайди); `null` — йўқ.
  final String? ctaKey;

  /// Амал фақат рўйхатдан ўтганга (прототип `reg:true`): меҳмонда тугма ўрнида «Рўйхатдан ўтиш».
  final bool registeredOnly;
}

/// Ҳамма қадамлар — прототип тартиби ва матнлари (①–⑦).
const kAvaTourSteps = <AvaTourStepSpec>[
  AvaTourStepSpec(
    id: AvaTourStepId.wallet,
    titleKey: 'tour_s_wallet_title',
    bodyKey: 'tour_s_wallet_body',
    subKey: 'tour_s_wallet_sub',
    ctaKey: 'tour_s_wallet_cta',
  ),
  AvaTourStepSpec(
    id: AvaTourStepId.supermarket,
    titleKey: 'tour_s_sm_title',
    bodyKey: 'tour_s_sm_body',
    subKey: 'tour_s_sm_sub',
    ctaKey: 'tour_s_sm_cta',
  ),
  AvaTourStepSpec(
    id: AvaTourStepId.markets,
    titleKey: 'tour_s_markets_title',
    bodyKey: 'tour_s_markets_body',
    subKey: 'tour_s_markets_sub',
    ctaKey: 'tour_s_markets_cta',
    registeredOnly: true,
  ),
  AvaTourStepSpec(
    id: AvaTourStepId.services,
    titleKey: 'tour_s_services_title',
    bodyKey: 'tour_s_services_body',
    subKey: 'tour_s_services_sub',
    ctaKey: 'tour_s_services_cta',
    registeredOnly: true,
  ),
  AvaTourStepSpec(
    id: AvaTourStepId.transport,
    titleKey: 'tour_s_transport_title',
    bodyKey: 'tour_s_transport_body',
    subKey: 'tour_s_transport_sub',
    ctaKey: 'tour_s_transport_cta',
    registeredOnly: true,
  ),
  AvaTourStepSpec(
    id: AvaTourStepId.plus,
    titleKey: 'tour_s_plus_title',
    bodyKey: 'tour_s_plus_body',
    subKey: 'tour_s_plus_sub',
    ctaKey: 'tour_s_plus_cta',
    registeredOnly: true,
  ),
  AvaTourStepSpec(
    id: AvaTourStepId.robot,
    titleKey: 'tour_s_robot_title',
    bodyKey: 'tour_s_robot_body',
    subKey: 'tour_s_robot_sub',
  ),
];

/// Қадам амали очадиган МАВЖУД оқим (бош экран [AvaTourStepSpec.ctaKey] тугмасини шу бўйича очади).
enum AvaTourCtaTarget {
  /// «Реклама бериш» (тепа банер).
  adCenter,

  /// Супермаркет.
  supermarket,

  /// Бозорга маҳсулот қўшиш — Аралаш «＋» шакли, «Қаерда сотасиз?» чиплари (туманда очиқ бозорлар).
  marketProduct,

  /// Хизмат эълони шакли.
  serviceAd,

  /// ＋ → «Ҳайдовчи бўлиш» иш панели.
  driverHub,

  /// ＋ → «Онлайн дўкон».
  myShop,
}

/// Эга 2026-12-19 (инвентаризация): ③ «Эълон бериш» бозорни кўрсатиб оддий эълон шаклини очарди → бозорга маҳсулот
/// қўшиш; ⑤ тугмаси «Батафсил» деб ҳайдовчи панелини очарди → ёзуви «Ҳайдовчи бўлиш» (амал ўша).
AvaTourCtaTarget? avaTourCtaTarget(AvaTourStepId step) => switch (step) {
      AvaTourStepId.wallet => AvaTourCtaTarget.adCenter,
      AvaTourStepId.supermarket => AvaTourCtaTarget.supermarket,
      AvaTourStepId.markets => AvaTourCtaTarget.marketProduct,
      AvaTourStepId.services => AvaTourCtaTarget.serviceAd,
      AvaTourStepId.transport => AvaTourCtaTarget.driverHub,
      AvaTourStepId.plus => AvaTourCtaTarget.myShop,
      AvaTourStepId.robot => null,
    };

/// ① қадамда тарифдан ўқилган нарх бўлса — шу матн (`{price}`); бўлмаса — [AvaTourStepSpec.subKey] (рақамсиз).
const kAvaTourWalletSubPriceKey = 'tour_s_wallet_sub_price';

/// Фойдаланувчи туманида кўринадиган бўлимлар бўйича қадамлар (тартиб — [kAvaTourSteps]). «1 / N» даги N — шу
/// рўйхат узунлиги: туманда ёпиқ бўлим турда ҳам йўқ.
List<AvaTourStepSpec> buildAvaTourSteps(Set<AvaTourStepId> visible) => [
      for (final s in kAvaTourSteps)
        if (visible.contains(s.id)) s,
    ];

/// Амал тугмаси ўрнида «Рўйхатдан ўтиш» чиқадими (меҳмон ва фақат рўйхатдан ўтганга амал).
bool avaTourCtaIsRegister(AvaTourStepSpec s, {required bool registered}) => s.registeredOnly && !registered;

/// «AVA'дан нима кутасиз?» жавоби (PROPOSED, Т2 тавсияси): турда «Сиз учун» қатори; кейин «Бугун AVA'да» тартиби.
enum AvaTourPersona { save, sell, job, drive, all }

const kAvaTourPersonaLabelKeys = <AvaTourPersona, String>{
  AvaTourPersona.save: 'tour_persona_save',
  AvaTourPersona.sell: 'tour_persona_sell',
  AvaTourPersona.job: 'tour_persona_job',
  AvaTourPersona.drive: 'tour_persona_drive',
  AvaTourPersona.all: 'tour_persona_all',
};

/// «Сиз учун: …» қатори (прототип `MINE`) — калит ёки `null`.
String? avaTourMineKey(AvaTourPersona? persona, AvaTourStepId step) => switch ((persona, step)) {
      (AvaTourPersona.save, AvaTourStepId.supermarket) => 'tour_mine_save_sm',
      (AvaTourPersona.sell, AvaTourStepId.markets) => 'tour_mine_sell_markets',
      (AvaTourPersona.sell, AvaTourStepId.plus) => 'tour_mine_sell_plus',
      (AvaTourPersona.job, AvaTourStepId.services) => 'tour_mine_job_services',
      (AvaTourPersona.drive, AvaTourStepId.transport) => 'tour_mine_drive_transport',
      (AvaTourPersona.drive, AvaTourStepId.plus) => 'tour_mine_drive_plus',
      _ => null,
    };

/// Тур ўзи кўрсатиладими — БИТТА белги ([AvaTourStore.kSeen], эга 2026-12-17): янги фойдаланувчи ҳам, янгиланишдан
/// кейинги эски фойдаланувчи ҳам бир марта кўради; кейин фақат «Иловани таништир» ([AvaTourHub.request]) орқали.
bool shouldAutoShowAvaTour({required bool seen}) => !seen;

/// Саломлашиш учун исм — биринчи сўз (бўш — исмсиз салом).
String avaTourFirstName(String fullName) {
  final t = fullName.trim();
  if (t.isEmpty) return '';
  return t.split(RegExp(r'\s+')).first;
}

/// Тур қандай тугади.
enum AvaTourEnd {
  /// Охиригача, «Бошлаш».
  finished,

  /// «Ўтказиб юбориш».
  skipped,

  /// «×» ёки «орқага».
  closed,

  /// Саломлашишда «Кейинроқ».
  later,

  /// Қадам амали ([AvaTourOutcome.step]) — мавжуд экран очилади.
  cta,

  /// Меҳмон «Рўйхатдан ўтиш»ни босди.
  register,
}

@immutable
class AvaTourOutcome {
  const AvaTourOutcome(this.end, {this.step, this.persona});

  final AvaTourEnd end;
  final AvaTourStepId? step;
  final AvaTourPersona? persona;

  bool get completed => end == AvaTourEnd.finished;

  /// Тур бош экранда тугади (якун, «Ўтказиб юбориш», «×») — бош экран силлиқ тепага қайтади (2026-12-17 веб
  /// текшируви: экран охирги қадам жойида қолиб кетарди). Амал/рўйхатдан ўтиш — бошқа экран очилади; «Кейинроқ» —
  /// саломлашишда, экран сурилмаган.
  bool get returnsHomeToTop => end == AvaTourEnd.finished || end == AvaTourEnd.skipped || end == AvaTourEnd.closed;
}

/// Қурилмадаги белгилар (SharedPreferences, ҳар бири try/catch — хусусий ойна/тозаланган маълумотда ҳам ишлайди).
/// Firestore'га ЁЗИЛМАЙДИ.
class AvaTourStore {
  const AvaTourStore();

  /// Тур ўзи бир марта кўрсатилди (кейин фақат «Иловани таништир» орқали).
  static const kSeen = 'ava_tour_seen_v1';

  /// Тур охиригача кўрилди (йўқ бўлса «Бугун AVA'да» ичида [Иловани таништир] таклиф қилинади — B4).
  static const kDone = 'ava_tour_done_v1';

  /// «AVA'дан нима кутасиз?» жавоби ([AvaTourPersona.name]; PROPOSED — фақат қурилмада).
  static const kPersona = 'ava_tour_persona_v1';

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint('[AvaTour] PREFS_UNAVAILABLE: $e');
      return null;
    }
  }

  /// Ўқиш хатоси (масалан, калитда бошқа турдаги қиймат) — `null`.
  Future<T?> _get<T>(T? Function(SharedPreferences p) read) async {
    try {
      final p = await _prefs();
      return p == null ? null : read(p);
    } catch (e) {
      debugPrint('[AvaTour] PREFS_READ_FAILED: $e');
      return null;
    }
  }

  Future<bool> seen() async => await _get((p) => p.getBool(kSeen)) ?? false;

  Future<bool> done() async => await _get((p) => p.getBool(kDone)) ?? false;

  Future<AvaTourPersona?> persona() async {
    final v = await _get((p) => p.getString(kPersona));
    for (final p in AvaTourPersona.values) {
      if (p.name == v) return p;
    }
    return null;
  }

  Future<void> markSeen() => _set((p) => p.setBool(kSeen, true));

  Future<void> markDone() => _set((p) => p.setBool(kDone, true));

  Future<void> savePersona(AvaTourPersona persona) => _set((p) => p.setString(kPersona, persona.name));

  Future<void> _set(Future<bool> Function(SharedPreferences p) write) async {
    try {
      final p = await _prefs();
      if (p != null) await write(p);
    } catch (e) {
      debugPrint('[AvaTour] PREFS_WRITE_FAILED: $e');
    }
  }
}

/// «Иловани таништир» — турни қайта очиш (кейин робот тугмаси B5 ва «Бугун AVA'да» B4 шуни чақиради). Бош саҳифа
/// ([HomeScreen]) [requests]ни тинглайди ва турни «Бош» табида очади.
abstract final class AvaTourHub {
  static final ValueNotifier<int> requests = ValueNotifier<int>(0);

  static void request() => requests.value++;

  /// Тур охиригача кўрилгач («Бошлаш») — «Бугун AVA'да» (B4) шу ерга уланади; ҳозир `null` (ҳеч нарса).
  static Future<void> Function(BuildContext context)? afterFinish;
}
