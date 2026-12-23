import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/utils/formatters.dart';
import '../../../repositories/service_config_repository.dart';
import '../../supermarket/data/sm_price_index_repository.dart';
import '../../supermarket/data/supermarket_repository.dart'
    show FirebaseSupermarketApi, SupermarketAccessCache, smTaxonomyCachedOrLoad;
import '../../supermarket/domain/sm_access.dart';
import '../../supermarket/domain/sm_taxonomy.dart';
import '../../supermarket/screens/supermarket_home_screen.dart' show openSupermarketWith;
import '../../supermarket/supermarket_controller.dart' show smBuyerRegionOf;
import '../agent/ava_agent_runtime.dart';
import '../agent/ava_ai_contract.dart' show AvaTarget;
import '../assistant_entry.dart' show AssistantChatGate, assistantChatOpen, assistantStatusOrNull, openAssistantEntry;
import '../digest/ava_digest_hub.dart' show AvaDigestHub, openAvaDigestScreen;
import '../digest/ava_digest_repository.dart' show AvaDigestStore;
import '../guide/ava_guide.dart' show AvaGuideHub;
import '../models/assistant_chat_context.dart';
import '../models/assistant_status.dart';
import '../robot/ava_helper_screen.dart';
import '../robot/robot_resolver.dart' show RobotMode;
import '../screens/assistant_chat_screen.dart';
import '../screens/price_search_screen.dart';
import '../services/assistant_service.dart';
import '../tour/ava_tour_model.dart' show AvaTourHub, AvaTourStore;
import 'ava_bubble_controller.dart';
import 'ava_price_tools.dart';
import 'ava_robot.dart';

/// Робот варақаси тугмалари (эга 2026-12-17: савол-жавоб AI'си ёпилади, робот — AI'сиз тугмалар; тур ⑦ қадами
/// матнидаги тартиб). Ҳар бири МАВЖУД экранни очади ([runAvaRobotButton]) — AI модели чақирилмайди.
/// Эга 2026-12-18: «Қаердан олсам арзон?» ([AvaRobotButton.where]) — мавжуд нарх қидируви ([PriceSearchScreen]).
/// Эга 2026-12-20 (батч 153): «Бугун нима арзон» ўрнига БИРИНЧИ қаторда «Ҳудудингиздаги янгиликлар» ([AvaRobotButton.news]
/// — дайжестнинг туман янгиликлари бўлими; номи шу бўлим сарлавҳаси калити `digest_s_news`, бир манба); «Бугун AVA'да»
/// тугмаси номи — «AVA'да мени имкониятларим» (`robot_btn_today`; дайжест карточкасининг ўз сарлавҳаси ўзгармайди).
enum AvaRobotButton { news, orders, money, where, today, tour }

const kAvaRobotButtonKeys = <AvaRobotButton, String>{
  AvaRobotButton.news: 'digest_s_news',
  AvaRobotButton.orders: 'robot_btn_orders',
  AvaRobotButton.money: 'robot_btn_money',
  AvaRobotButton.where: 'robot_btn_where',
  AvaRobotButton.today: 'robot_btn_today',
  AvaRobotButton.tour: 'robot_btn_tour',
};

const _kAvaRobotButtonIcons = <AvaRobotButton, IconData>{
  AvaRobotButton.news: Icons.campaign_outlined,
  AvaRobotButton.orders: Icons.receipt_long_outlined,
  AvaRobotButton.money: Icons.account_balance_wallet_outlined,
  AvaRobotButton.where: Icons.travel_explore_outlined,
  AvaRobotButton.today: Icons.wb_sunny_outlined,
  AvaRobotButton.tour: Icons.explore_outlined,
};

/// Тугма амали: «Ҳудудингиздаги янгиликлар» — «Бугун AVA'да» туман янгиликлари бўлимида; «Буюртмаларим» — «Хабарлар»
/// → «Буюртмалар» (`orders.all`); «Пулим нимага ечилди» — ҳамён (операциялар тарихи, `wallet.home`); «Қаердан олсам
/// арзон?» — нарх қидируви ([openAvaPriceSearch]); «AVA'да мени имкониятларим» — дайжест тўлиқ экрани; «Иловани
/// таништир» — тур ([AvaTourHub.request]). Нишонлар — ягона навигатор орқали (дарвоза ва телефон ўша ерда).
/// [openDigest], [openPriceSearch] — тест учун (сукут [openAvaDigestScreen], [openAvaPriceSearch]).
Future<void> runAvaRobotButton(
  BuildContext context,
  AvaRobotButton b, {
  Future<void> Function(BuildContext context, {bool scrollToNews})? openDigest,
  Future<void> Function(BuildContext context)? openPriceSearch,
}) async {
  debugPrint('[AvaBubble] action=robot_button button=${b.name}');
  final digest = openDigest ?? openAvaDigestScreen;
  switch (b) {
    case AvaRobotButton.news:
      await digest(context, scrollToNews: true);
    case AvaRobotButton.orders:
      await AvaAgentRuntime.navigator.open(context, const AvaTarget('orders.all'));
    case AvaRobotButton.money:
      await AvaAgentRuntime.navigator.open(context, const AvaTarget('wallet.home'));
    case AvaRobotButton.where:
      await (openPriceSearch ?? openAvaPriceSearch)(context);
    case AvaRobotButton.today:
      await digest(context);
    case AvaRobotButton.tour:
      AvaTourHub.request();
  }
}

/// Янги фойдаланувчи муддати (эга 2026-12-23 «Маъқул, 7 кун етарли»).
const kAvaRobotNewUserPeriod = Duration(days: 7);

/// Варақ тепаси (эга 2026-12-23): ЯНГИ фойдаланувчи — тур охиригача кўрилмаган ЁКИ илова биринчи очилганидан 7 кун
/// ўтмаган; ҚАЙТГАН — одатий блок. Соф функция.
bool avaRobotIsNewUser({required bool tourDone, required DateTime firstOpen, required DateTime now}) =>
    !tourDone || now.difference(firstOpen) < kAvaRobotNewUserPeriod;

/// Қурилмадаги белгилардан: тур — [AvaTourStore.done] (`ava_tour_done_v1`), биринчи очилиш — мавжуд
/// [AvaDigestStore.firstOpen] (`ava_digest_first_open_v1`; йўқ ёки бузуқ бўлса — ҳозир ёзилади). Ўқиб бўлмаса —
/// янги (таништирув таклифи зарарсиз).
Future<bool> avaRobotNewUserNow({AvaTourStore tour = const AvaTourStore(), AvaDigestStore? store, DateTime? now}) async {
  final n = now ?? DateTime.now();
  try {
    final done = await tour.done();
    final first = await (store ?? AvaDigestHub.store()).firstOpen(n);
    return avaRobotIsNewUser(tourDone: done, firstOpen: first, now: n);
  } catch (e) {
    debugPrint('[AvaBubble] ROBOT_NEW_USER_CHECK_FAILED: $e');
    return true;
  }
}

/// «Қаердан олсам арзон?» (эга 2026-12-18) — [PriceSearchScreen]. Эга 2026-12-20 (релиз 154): экранда қидирув ва сервер
/// чақируви йўқ — фақат Супермаркет / FOOD City изоҳи ва тугмалари; шунинг учун телефон талаб қилинмайди (аввал сервер
/// `requireUid` сабабли меҳмонга рўйхатдан ўтиш таклиф қилинарди). Эркин AI ЧАТ калитига ва «chatgpt» модул
/// дарвозасига ҚАРАМАЙДИ — `price_search.home` нишони ишлатилмайди. [push] — тест учун.
Future<void> openAvaPriceSearch(
  BuildContext context, {
  Future<void> Function(Widget screen)? push,
}) async {
  const screen = PriceSearchScreen();
  final nav = Navigator.of(context);
  await (push ?? (Widget s) => nav.push<void>(MaterialPageRoute<void>(builder: (_) => s)))(screen);
}

/// Экранга мос тайёр саволлар (канвас BubbleQuestions, эга 2026-12-13 «саволларини мантиқан ўзгартир»):
/// фақат AI ҲОЗИР жавоб бера оладиганлари («ишлайди»). Янги восита керак бўлганлари (буюртмам қаерда, такси нархи,
/// пулим нимага ечилди) — [kAvaAgentQuickQuestions], фақат агент шу фойдаланувчига очиқ бўлса (Қ3, эга 2026-12-15).
const kAvaQuickQuestions = <String, List<String>>{
  AvaBubbleModules.home: ['ava_q_what_can', 'ava_q_letter'],
  AvaBubbleModules.supermarket: ['ava_q_plov_list', 'ava_q_what_can'],
  AvaBubbleModules.markets: ['ava_q_post_ad', 'ava_q_what_can'],
  AvaBubbleModules.taxi: ['ava_q_intercity', 'ava_q_what_can'],
  AvaBubbleModules.wallet: ['ava_q_topup', 'ava_q_what_can'],
};

List<String> avaQuickQuestionsFor(String module) =>
    kAvaQuickQuestions[module] ?? kAvaQuickQuestions[AvaBubbleModules.home]!;

/// Восита талаб қиладиган саволлар (Қ3, эга 2026-12-15: «агент босқичи очиқ бўлса кўрсатилади»; таклиф макети 6) —
/// фақат `assistantGetStatus.agent.enabled` да, одатдаги саволлардан ОЛДИН. Ўчиқ бўлса варақа ўзгармайди.
/// «Бугун нима арзонлашди?» бу ерда йўқ — у AI'сиз нарх воситаси ([AvaPriceTools], Қ4).
const kAvaAgentQuickQuestions = <String, List<String>>{
  AvaBubbleModules.home: ['ava_q_orders_where', 'ava_q_money_why'],
  AvaBubbleModules.supermarket: ['ava_q_sm_weekly', 'ava_q_orders_where'],
  AvaBubbleModules.taxi: ['ava_q_taxi_price', 'ava_q_orders_where'],
  AvaBubbleModules.wallet: ['ava_q_money_why'],
};

/// [avaQuickQuestionsFor] каби: номаълум экран — бош саҳифа саволлари.
List<String> avaAgentQuickQuestionsFor(String module) =>
    kAvaAgentQuickQuestions[kAvaQuickQuestions.containsKey(module) ? module : AvaBubbleModules.home] ?? const [];

/// Пуфакча экран тури → `context.module` (`kKnownModuleIds`, шартнома v1 §1). Бир модулга тенг бўлмаган экран (бош
/// саҳифа, ҳамён, бозорлар — бир нечта бозор модули) — `null`: майдон юборилмайди. `taxi` белгисини фақат
/// шаҳарлараро такси экрани қўяди (`intercity_taxi_screen.dart`).
const kAvaBubbleContextModules = <String, String>{
  AvaBubbleModules.supermarket: 'supermarket',
  AvaBubbleModules.taxi: 'intercity',
};

/// Робот варақасидан чатга узатиладиган экран ҳолати (шахсий маълумотсиз).
AssistantChatContext avaBubbleChatContext({required String module, String? subject, String? activeDistrictId}) =>
    AssistantChatContext(
      module: kAvaBubbleContextModules[module],
      subject: subject,
      activeDistrictId: activeDistrictId ?? GeoContext.active.districtId,
    );

/// Мини-варақа натижаси: [prompt] — юбориладиган савол; `null` — «Тўлиқ чат» (бўш суҳбат).
/// [groupId] — нарх воситасидан қатор танланди: Супермаркетда шу гуруҳ очилади (чат эмас).
/// [button] — робот тугмаси ([runAvaRobotButton]; чат эмас).
class AvaQuickResult {
  const AvaQuickResult(this.prompt)
      : groupId = null,
        button = null,
        about = false,
        helper = false,
        helperMode = null,
        helperText = null;
  const AvaQuickResult.openGroup(String this.groupId)
      : prompt = null,
        button = null,
        about = false,
        helper = false,
        helperMode = null,
        helperText = null;
  const AvaQuickResult.button(AvaRobotButton this.button)
      : prompt = null,
        groupId = null,
        about = false,
        helper = false,
        helperMode = null,
        helperText = null;

  /// «Бу экран ҳақида» (эга 2026-12-20, G1) — шу бўлим таништируви қайта ([AvaGuideHub.about]).
  const AvaQuickResult.about()
      : prompt = null,
        groupId = null,
        button = null,
        about = true,
        helper = false,
        helperMode = null,
        helperText = null;

  /// «AVA ёрдамчиси» (эга 2026-12-23): 4 тугмадан бири ёки ёзилган матн → тўлиқ экран [AvaHelperScreen].
  const AvaQuickResult.helper({this.helperMode, this.helperText})
      : prompt = null,
        groupId = null,
        button = null,
        about = false,
        helper = true;
  final String? prompt;
  final String? groupId;
  final AvaRobotButton? button;
  final bool about;
  final bool helper;
  final RobotMode? helperMode;
  final String? helperText;
}

/// Эркин AI савол-жавоби (саволлар, ёзиш майдони, «Тўлиқ чат») кўринадими: фақат сервер калити ЁҚИҚ бўлса
/// (`assistantGetStatus.enabled` = `settings/assistant.enabled`). Эга 2026-12-17: савол-жавоб ёпилади — калит
/// ўчирилгач (ёки ҳолат олинмаса, меҳмонда) варақада фақат AI'сиз тугмалар; чат коди шу калит ортида ухлаб туради.
/// Қоида — ягона [assistantChatOpen] («＋» «AVA AI» ва «chatgpt» плиткаси ҳам шунга қарайди).
bool avaQuickAiVisible(AssistantStatus? s) => assistantChatOpen(s);

/// «Бугун N та савол қолди» — фақат 3 та ва ундан кам қолганда (канвас: «7» белгиси олиб ташланди).
int? avaQuickRemaining(AssistantStatus? s) {
  if (s == null || s.pro || s.unlimited) return null;
  final n = s.remainingToday;
  return n <= 3 ? n : null;
}

/// Пуфакча очувчиси — [openAvaBubbleAssistant] нинг пуфакча узатадиган қисми ([AvaBubbleOverlay.open]; тестда
/// алмаштирилади, лекин [AvaBubbleTarget] майдонларини узатиш overlay'нинг ўз коди бўлиб қолади — review bubble-nav-2).
typedef AvaBubbleAssistantOpen = Future<void> Function(
  NavigatorState nav, {
  required String module,
  bool scoped,
  String? subject,
  Future<void> Function(String groupId)? openGroup,
});

/// Пуфакча босилди — мини-варақа: тепада AI'сиз тугмалар ([AvaRobotButton], эга 2026-12-17; меҳмонга ҳам — тарифлар
/// варақаси эмас), остида AI савол-жавоби фақат сервер калити ёқиқ бўлса ([avaQuickAiVisible]): савол танланса/ёзилса
/// AVA чат шу савол билан очилади. `assistantGetStatus` фақат рўйхатдан ўтганда, шу ерда БИР марта (чат ҳам шуни
/// ишлатади). Бош саҳифа / Супермаркет / Бозорларда — нарх воситалари ([AvaPriceTools], [subject] — жорий гуруҳ).
/// Нарх воситалари фақат:
/// * экран белгили бўлса ([scoped]; белгисиз экранда [module] сукут «home» — у ерда восита йўқ, review app-logic-5);
/// * Супермаркет очиладиган бўлса (қатор Супермаркетни очади; ўчиқ модулга йўл йўқ).
/// Қатор танланса — [openGroup] (пуфакчада: стекдаги мавжуд Супермаркет, ўша сават — review app-logic-1); йўқ —
/// янги Супермаркет ([openSupermarketWith]) бошланғич гуруҳ ПУФАКЧАДАН белгиси билан (`initialFromBubble`, эга
/// 2026-12-14, қарор 1 = B: каталог юкланаётганда устида бошқа экран очилса — гуруҳ очилмайди).
/// [phone], [service], [push], [regionId], [peekAccess], [loadAccess], [supermarketOpen], [priceApi], [loadTaxonomy],
/// [loadRegionNames], [openSupermarket] (сукут [openSupermarketWith]), [runButton] (сукут [runAvaRobotButton]) — тест
/// учун.
/// Эга 2026-12-17 («кўрсатилаверсин»): меҳмонга ҳам «AVA AI» кириши — сервер калити ёқиқ бўлса ([guestChat], сукут
/// [AssistantChatGate.load] — «＋» ва плитка билан ўша сеанс ҳолати); босилса чат эмас, [openAssistantEntry] меҳмон
/// варақаси — рўйхатдан ўтиш ([openGuestEntry] — тест учун).
Future<void> openAvaBubbleAssistant(
  NavigatorState nav, {
  required String module,
  bool scoped = false,
  String? subject,
  Future<String> Function()? phone,
  AssistantService? service,
  Future<void> Function(Widget screen)? push,
  String? regionId,
  SmAccess? Function()? peekAccess,
  Future<SmAccess> Function()? loadAccess,
  bool Function()? supermarketOpen,
  SmPriceIndexApi? priceApi,
  Future<SmTaxonomy?> Function()? loadTaxonomy,
  Future<Map<String, String>> Function(String lang)? loadRegionNames,
  Future<void> Function(String groupId)? openGroup,
  Future<void> Function(NavigatorState nav, {String? initialGroupId, bool initialFromBubble})? openSupermarket,
  Future<void> Function(BuildContext context, AvaRobotButton button)? runButton,
  Future<bool> Function()? guestChat,
  Future<void> Function(BuildContext context)? openGuestEntry,
  AvaGuideHub? guide,
  Future<bool> Function()? newUser,
}) async {
  final ctx = nav.overlay?.context ?? nav.context;
  // Шу экран бўлимининг таништируви (модул ёпиқ — йўқ).
  final hub = guide ?? AvaGuideHub.instance;
  final aboutSection = scoped ? hub.sectionForModule(module) : null;
  final pushScreen = push ?? (Widget s) => nav.push<void>(MaterialPageRoute<void>(builder: (_) => s));
  final p = phoneDigits(await (phone ?? _savedPhone)());
  if (!ctx.mounted) return;
  // Меҳмон — тўлиқ ҳолат сўралмайди (AI чат серверда телефон талаб қилади): варақада AI'сиз тугмалар ва калит ёқиқ
  // бўлса фақат «AVA AI» кириши (рўйхатдан ўтиш варақасига).
  final registered = p.length >= 9;
  final svc = registered ? (service ?? AssistantService()) : null;
  final status = svc == null ? null : assistantStatusOrNull(svc);
  final guestOpen = registered ? null : (guestChat ?? () => AssistantChatGate.load(p))();
  // Супермаркет билан бир хил вилоят — сервер рухсатидаги ХИЗМАТ вилояти (туман админ томонидан бошқа вилоят
  // марказига уланган бўлиши мумкин, `settings/sm_service_regions`). Шу сессиядаги рухсат (≤ 30 дақ) — дарҳол;
  // йўқ — варақа кутмай очилади, вилоят рухсат сўровидан (5 дақ кеш) келади. Илова ҳудуди (география) — фақат
  // рухсат олинмаса (контроллер қоидаси, [smBuyerRegionOf]; review contract-parity-3).
  final peek = regionId != null ? null : (peekAccess ?? SupermarketAccessCache.peekStale)();
  final region = regionId ?? (peek == null ? '' : smBuyerRegionOf(peek));
  final Future<String> Function()? resolveRegion = regionId == null && peek == null
      ? () async {
          SmAccess? access;
          try {
            // Хатода кеш `SmAccess.denied` қайтаради; ташласа (масалан, Firebase тайёр эмас) — ўша қоида.
            access = await (loadAccess ?? () => SupermarketAccessCache.get(FirebaseSupermarketApi.shared))();
          } catch (e) {
            debugPrint('[AvaBubble] SM_ACCESS_FAILED: $e');
          }
          return smBuyerRegionOf(access);
        }
      : null;
  final group = module == AvaBubbleModules.supermarket ? subject : null;
  final priceTools = scoped &&
      kAvaPriceModules.contains(module) &&
      (region.isNotEmpty || resolveRegion != null) &&
      (supermarketOpen ?? () => ServiceConfigHolder.isOpenable('supermarket'))();
  final taxonomy = loadTaxonomy ?? smTaxonomyCachedOrLoad;
  final names = loadRegionNames ?? avaRegionNamesLoad;
  // Варақ тепаси: янги фойдаланувчи — таништирув/эълон блоки (қурилмадаги икки белги, тармоқсиз). Варақ кутмасдан
  // очилади — белги ўқилгач блок кўринади.
  final isNew = (newUser ?? avaRobotNewUserNow)();
  final r = await showModalBottomSheet<AvaQuickResult>(
    context: ctx,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetCtx) => AvaQuickSheet(
      module: module,
      status: status,
      guestChat: guestOpen,
      about: aboutSection != null,
      newUser: isNew,
      tools: priceTools
          ? AvaPriceTools(
              regionId: region,
              resolveRegion: resolveRegion,
              groupId: group,
              api: priceApi ?? FirebaseSmPriceIndexApi.shared,
              // Номлар сессияда эсда (review app-logic-6): ҳар варақада ~158 KB таксономия ва geo_regions ўқилмайди.
              loadTaxonomy: () => AvaPriceNamesCache.taxonomy(taxonomy),
              loadRegionNames: (lang) => AvaPriceNamesCache.regionNames(lang, names),
              onOpenGroup: (id) => Navigator.pop(sheetCtx, AvaQuickResult.openGroup(id)),
            )
          : null,
    ),
  );
  final kind = r == null
      ? 'closed'
      : (r.helper
          ? 'helper'
          : (r.about
              ? 'about'
              : (r.button != null ? 'button' : (r.groupId != null ? 'group' : (r.prompt == null ? 'full' : 'ask')))));
  debugPrint('[AvaBubble] open module=$module registered=$registered result=$kind');
  if (r == null) return;
  if (r.helper) {
    // Меҳмонга ҳам: экранлар очилишида телефон/дарвоза навигаторда текширилади.
    await pushScreen(AvaHelperScreen(mode: r.helperMode, initialText: r.helperText));
    return;
  }
  if (r.about) {
    if (aboutSection != null) hub.about(aboutSection.id);
    return;
  }
  final button = r.button;
  if (button != null) {
    if (ctx.mounted) await (runButton ?? runAvaRobotButton)(ctx, button);
    return;
  }
  final groupId = r.groupId;
  if (groupId != null) {
    // Шу гуруҳ экранида турибди — варақа ёпилгани етарли (устига яна Супермаркет очилмасин).
    if (groupId == group) return;
    await (openGroup ??
        (id) => (openSupermarket ?? openSupermarketWith)(nav, initialGroupId: id, initialFromBubble: true))(groupId);
    return;
  }
  // Чат — фақат рўйхатдан ўтганга (варақа саволларни фақат калит ёқиқ бўлса кўрсатади). Меҳмон «AVA AI» ни босди —
  // «＋» ва плиткадагидек меҳмон варақаси (рўйхатдан ўтиш), чат эмас.
  if (svc == null) {
    if (ctx.mounted) {
      await (openGuestEntry ?? (c) => openAssistantEntry(c, phone: p, push: pushScreen))(ctx);
    }
    return;
  }
  await pushScreen(AssistantChatScreen(
    phone: p,
    service: svc,
    initialStatus: status,
    initialPrompt: r.prompt,
    initialContext: avaBubbleChatContext(module: module, subject: subject),
  ));
}

Future<String> _savedPhone() async => (await SharedPreferences.getInstance()).getString('user_phone') ?? '';

/// Вилоят номлари (`geo_regions`, фаоллари) — фойдаланувчи тилида (нарх воситалари ва пуфакча хабарлари).
Future<Map<String, String>> avaRegionNamesLoad(String lang) async =>
    {for (final r in await ServiceConfigRepository().fetchRegions()) r.id: r.nameFor(lang)};

class AvaQuickSheet extends StatefulWidget {
  const AvaQuickSheet(
      {super.key,
      required this.module,
      this.status,
      this.guestChat,
      this.animateRobot = true,
      this.tools,
      this.about = false,
      this.newUser});

  final String module;

  /// Янги фойдаланувчими ([avaRobotIsNewUser]) — тепада таништирув/эълон блоки ([AvaHelperNewUserBlock]). `null` —
  /// одатий блок; ўқилаётганда блок жойи бўш (бир блокдан бошқасига сакраш бўлмасин).
  final Future<bool>? newUser;

  /// «Бу экран ҳақида» тугмаси (шу экран бўлимининг йўриқномаси бор — G1).
  final bool about;
  final Future<AssistantStatus?>? status;

  /// Эга 2026-12-17: меҳмон — сервер калити ёқиқми (фақат «AVA AI» кириши кўринади, саволлар ва ёзиш майдони йўқ).
  final Future<bool>? guestChat;
  final bool animateRobot;

  /// Саволлар остидаги воситалар (нарх воситалари); `null` — йўқ.
  final Widget? tools;

  @override
  State<AvaQuickSheet> createState() => _AvaQuickSheetState();
}

class _AvaQuickSheetState extends State<AvaQuickSheet> {
  final _input = TextEditingController();
  AssistantStatus? _status;
  bool _statusDone = false;
  bool _guestChat = false;

  /// `null` — ҳали ўқиляпти.
  bool? _newUser;

  @override
  void initState() {
    super.initState();
    final nu = widget.newUser;
    if (nu == null) {
      _newUser = false;
    } else {
      nu.then((v) {
        if (mounted) setState(() => _newUser = v);
      }, onError: (Object _) {
        if (mounted) setState(() => _newUser = true);
      });
    }
    widget.guestChat?.then((open) {
      if (mounted && open) setState(() => _guestChat = true);
    });
    final f = widget.status;
    if (f == null) {
      _statusDone = true;
    } else {
      f.then((s) {
        if (!mounted) return;
        setState(() {
          _status = s;
          _statusDone = true;
        });
      });
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _ask(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    Navigator.pop(context, AvaQuickResult(t));
  }

  /// Мавжуд бандлар — «AVA ёрдамчиси» блоки остида кичик қатор (эга 2026-12-23, намуна v2).
  Widget _row(BuildContext context, {required Key key, required IconData icon, required String text, required VoidCallback onTap}) =>
      InkWell(
        key: key,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 9),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFF5EBD7)))),
          child: Row(children: [
            Icon(icon, size: 18, color: const Color(0xFF854F0B)),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13.5, color: Color(0xFF5F5E5A)))),
          ]),
        ),
      );

  Widget _button(BuildContext context, AvaRobotButton b) => _row(
        context,
        key: ValueKey('ava_robot_btn_${b.name}'),
        icon: _kAvaRobotButtonIcons[b]!,
        text: context.tr(kAvaRobotButtonKeys[b]!),
        onTap: () => Navigator.pop(context, AvaQuickResult.button(b)),
      );

  @override
  Widget build(BuildContext context) {
    final ai = avaQuickAiVisible(_status);
    final left = ai ? avaQuickRemaining(_status) : null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        // Нарх воситаси очилса (14 вилоятгача қатор) ёки клавиатура чиқса — варақа экрандан ошмасин, айлансин.
        child: SingleChildScrollView(
          child: Padding(
          key: const ValueKey('ava_quick_sheet'),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              AvaRobot(
                size: 44,
                mood: _statusDone ? AvaRobotMood.listening : AvaRobotMood.thinking,
                animate: widget.animateRobot,
              ),
              const SizedBox(width: 10),
              // Эга 2026-12-23: сарлавҳа «AVA ёрдамчиси» (робот AI эмас). Ухлаб турган AI чат калити ёқилсагина —
              // аввалги сарлавҳа ва изоҳ (чат йўли ўзгармайди).
              Expanded(
                child: ai
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(context.tr('ava_bubble_title'),
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                        Text(context.tr('ava_bubble_sub'), style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700)),
                      ])
                    : Text(context.tr('robot_nav_brand'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF854F0B))),
              ),
            ]),
            const SizedBox(height: 10),
            // «AVA ёрдамчиси» (эга 2026-12-23) — БИРИНЧИ: ёзиш майдони ва 4 тугма → тўлиқ экран. Янги фойдаланувчига —
            // таништирув (мавжуд тур тугмаси) ва эълон; одатий блок «Бошқа ёрдам» ичида.
            if (_newUser == null)
              const SizedBox(key: ValueKey('robot_top_pending'), height: 8)
            else if (_newUser!)
              AvaHelperNewUserBlock(
                onTour: () => Navigator.pop(context, const AvaQuickResult.button(AvaRobotButton.tour)),
                onAnnounce: () => Navigator.pop(context, const AvaQuickResult.helper(helperMode: RobotMode.announce)),
                onMode: (m) => Navigator.pop(context, AvaQuickResult.helper(helperMode: m)),
                onText: (t) => Navigator.pop(context, AvaQuickResult.helper(helperText: t)),
              )
            else
              AvaHelperBlock(
                onMode: (m) => Navigator.pop(context, AvaQuickResult.helper(helperMode: m)),
                onText: (t) => Navigator.pop(context, AvaQuickResult.helper(helperText: t)),
              ),
            const SizedBox(height: 12),
            // Эга 2026-12-17: AI'сиз тугмалар — доим (меҳмонга ҳам), AI модели чақирилмайди. 12-23: кичик қаторлар.
            Column(
              key: const ValueKey('ava_robot_buttons'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.about)
                  _row(
                    context,
                    key: const ValueKey('ava_robot_btn_about'),
                    icon: Icons.lightbulb_outline_rounded,
                    text: context.tr('guide_about'),
                    onTap: () => Navigator.pop(context, const AvaQuickResult.about()),
                  ),
                for (final b in AvaRobotButton.values) _button(context, b),
              ],
            ),
            if (ai) ...[
              const SizedBox(height: 8),
              Wrap(key: const ValueKey('ava_quick_ai'), spacing: 8, runSpacing: 8, children: [
                if (_status?.agent.enabled == true)
                  for (final (i, k) in avaAgentQuickQuestionsFor(widget.module).indexed)
                    ActionChip(
                      key: ValueKey('ava_quick_agent_q$i'),
                      label: Text(context.tr(k)),
                      onPressed: () => _ask(context.tr(k)),
                    ),
                for (final (i, k) in avaQuickQuestionsFor(widget.module).indexed)
                  ActionChip(
                    key: ValueKey('ava_quick_q$i'),
                    label: Text(context.tr(k)),
                    onPressed: () => _ask(context.tr(k)),
                  ),
              ]),
            ],
            // Калит — AI қисми ҳолат келгач қўшилганда восита қайта яратилмасин (нарх ҳужжатлари иккинчи марта ўқилмайди).
            if (widget.tools != null) KeyedSubtree(key: const ValueKey('ava_quick_tools'), child: widget.tools!),
            if (left != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  context.trMsg('ava_bubble_left', params: {'count': '$left'}),
                  key: const ValueKey('ava_quick_left'),
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700),
                ),
              ),
            if (ai) ...[
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('ava_quick_input'),
                controller: _input,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: _ask,
                decoration: InputDecoration(
                  hintText: context.tr('ava_bubble_hint'),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  isDense: true,
                  suffixIcon: IconButton(
                    key: const ValueKey('ava_quick_send'),
                    icon: const Icon(Icons.arrow_upward_rounded),
                    onPressed: () => _ask(_input.text),
                  ),
                ),
              ),
            ],
            // AI чатга кириш. Эга 2026-12-17: номи «＋» банди ва «chatgpt» плиткаси билан БИР калит — «AVA AI»; меҳмонга
            // ҳам (калит ёқиқ бўлса) — босилса рўйхатдан ўтиш варақаси.
            if (ai || _guestChat)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const ValueKey('ava_quick_full'),
                  onPressed: () => Navigator.pop(context, const AvaQuickResult(null)),
                  child: Text(context.tr('home_module_chatgpt')),
                ),
              ),
          ]),
          ),
        ),
      ),
    );
  }
}
