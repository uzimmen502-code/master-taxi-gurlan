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
import '../assistant_entry.dart';
import '../models/assistant_chat_context.dart';
import '../models/assistant_status.dart';
import '../screens/assistant_chat_screen.dart';
import '../services/assistant_service.dart';
import 'ava_bubble_controller.dart';
import 'ava_price_tools.dart';
import 'ava_robot.dart';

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
class AvaQuickResult {
  const AvaQuickResult(this.prompt) : groupId = null;
  const AvaQuickResult.openGroup(String this.groupId) : prompt = null;
  final String? prompt;
  final String? groupId;
}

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

/// Пуфакча босилди: рўйхатдан ўтмаган — ҳозирги кириш варақаси (тарифлар, рўйхатдан ўтиш); ўтган — мини-варақа,
/// савол танланса/ёзилса AVA чат шу савол билан очилади. `assistantGetStatus` фақат шу ерда, БИР марта (чат ҳам шуни
/// ишлатади). Бош саҳифа / Супермаркет / Бозорларда — нарх воситалари ([AvaPriceTools], [subject] — жорий гуруҳ).
/// Нарх воситалари фақат:
/// * экран белгили бўлса ([scoped]; белгисиз экранда [module] сукут «home» — у ерда восита йўқ, review app-logic-5);
/// * Супермаркет очиладиган бўлса (қатор Супермаркетни очади; ўчиқ модулга йўл йўқ).
/// Қатор танланса — [openGroup] (пуфакчада: стекдаги мавжуд Супермаркет, ўша сават — review app-logic-1); йўқ —
/// янги Супермаркет ([openSupermarketWith]) бошланғич гуруҳ ПУФАКЧАДАН белгиси билан (`initialFromBubble`, эга
/// 2026-12-14, қарор 1 = B: каталог юкланаётганда устида бошқа экран очилса — гуруҳ очилмайди).
/// [phone], [service], [push], [regionId], [peekAccess], [loadAccess], [supermarketOpen], [priceApi], [loadTaxonomy],
/// [loadRegionNames], [openSupermarket] (сукут [openSupermarketWith]) — тест учун.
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
}) async {
  final ctx = nav.overlay?.context ?? nav.context;
  final pushScreen = push ?? (Widget s) => nav.push<void>(MaterialPageRoute<void>(builder: (_) => s));
  final p = phoneDigits(await (phone ?? _savedPhone)());
  if (!ctx.mounted) return;
  if (p.length < 9) {
    debugPrint('[AvaBubble] open module=$module registered=false → entry');
    await openAssistantEntry(ctx, phone: p, push: pushScreen);
    return;
  }
  final svc = service ?? AssistantService();
  final status = assistantStatusOrNull(svc);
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
  final r = await showModalBottomSheet<AvaQuickResult>(
    context: ctx,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetCtx) => AvaQuickSheet(
      module: module,
      status: status,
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
  final kind = r == null ? 'closed' : (r.groupId != null ? 'group' : (r.prompt == null ? 'full' : 'ask'));
  debugPrint('[AvaBubble] open module=$module result=$kind');
  if (r == null) return;
  final groupId = r.groupId;
  if (groupId != null) {
    // Шу гуруҳ экранида турибди — варақа ёпилгани етарли (устига яна Супермаркет очилмасин).
    if (groupId == group) return;
    await (openGroup ??
        (id) => (openSupermarket ?? openSupermarketWith)(nav, initialGroupId: id, initialFromBubble: true))(groupId);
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
  const AvaQuickSheet({super.key, required this.module, this.status, this.animateRobot = true, this.tools});

  final String module;
  final Future<AssistantStatus?>? status;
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

  @override
  void initState() {
    super.initState();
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

  @override
  Widget build(BuildContext context) {
    final left = avaQuickRemaining(_status);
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
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(context.tr('ava_bubble_title'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  Text(context.tr('ava_bubble_sub'), style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700)),
                ]),
              ),
            ]),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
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
            if (widget.tools != null) widget.tools!,
            if (left != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  context.trMsg('ava_bubble_left', params: {'count': '$left'}),
                  key: const ValueKey('ava_quick_left'),
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700),
                ),
              ),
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
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const ValueKey('ava_quick_full'),
                onPressed: () => Navigator.pop(context, const AvaQuickResult(null)),
                child: Text(context.tr('ava_bubble_full_chat')),
              ),
            ),
          ]),
          ),
        ),
      ),
    );
  }
}
