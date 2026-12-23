import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../agent/ava_agent_runtime.dart';
import '../agent/ava_ai_contract.dart' show AvaTarget;
import '../../supermarket/data/supermarket_repository.dart' show smTaxonomyPeek;
import '../floating/ava_robot.dart';
import 'robot_dictionary.dart';
import 'robot_resolver.dart';
import 'robot_unknown_reporter.dart';

// «AVA ёрдамчиси» (эга 2026-12-23, намуна `preview/robot_navigator_mock_v2.html`): робот варағидаги ёзиш майдони + 4
// катта тугма ва тўлиқ экран суҳбати. Мақсад аниқ — экран ДАРҲОЛ очилади (тасдиқлаш ойнаси йўқ), пастда 2 сониялик
// хабар; ноаниқ — битта савол, жавоблар тугмада. Робот ҲЕЧ ҚАЧОН нашр қилмайди. Фақат ёзиш (микрофон йўқ).

const _kPage = AvaLight.brandSoft;
const _kInk = Color(0xFF2C2C2A);
const _kText = Color(0xFF5F5E5A);
const _kAccent = Color(0xFF854F0B);
const _kOnBrand = Color(0xFF412402);
const _kBorder = Color(0xFFFFC56B);
const _kTile = Color(0xFFFFF7E8);
const _kTileIcon = Color(0xFFC2541E);
const _kChip = Color(0xFFFAEEDA);
const _kChipInk = Color(0xFF633806);
const _kOptBorder = Color(0xFFEAD9B8);
const _kHint = Color(0xFF888780);
const _kToast = Color(0xFF2C2C2A);

/// Ёрдамчи контекстлари белгилари (варақ тугмалари ва саломдаги белгилар қатори — бир манба).
const kRobotModeIcons = <RobotMode, IconData>{
  RobotMode.sell: Icons.sell_outlined,
  RobotMode.buy: Icons.shopping_bag_outlined,
  RobotMode.announce: Icons.campaign_outlined,
  RobotMode.service: Icons.handyman_outlined,
  RobotMode.job: Icons.work_outline,
};

const _kModeTitleKeys = <RobotMode, String>{
  RobotMode.sell: 'robot_title_sell',
  RobotMode.buy: 'robot_title_buy',
  RobotMode.announce: 'robot_title_announce',
  RobotMode.service: 'robot_title_service',
  RobotMode.job: 'robot_mode_job',
};

const _kModeAskKeys = <RobotMode, String>{
  RobotMode.sell: 'robot_ask_sell',
  RobotMode.buy: 'robot_ask_buy',
  RobotMode.announce: 'robot_ask_announce',
  RobotMode.service: 'robot_ask_service',
  RobotMode.job: 'robot_ask_job',
};

const _kModeHintKeys = <RobotMode, String>{
  RobotMode.sell: 'robot_hint_sell',
  RobotMode.buy: 'robot_hint_buy',
  RobotMode.announce: 'robot_hint_announce',
  RobotMode.service: 'robot_hint_service',
  RobotMode.job: 'robot_hint_job',
};

IconData _choiceIcon(RobotChoice c) => switch (c.intent) {
      RobotIntent.sell => Icons.sell_outlined,
      RobotIntent.need => Icons.shopping_bag_outlined,
      RobotIntent.rentOut => Icons.key_outlined,
      RobotIntent.offer => Icons.handyman_outlined,
      RobotIntent.hire => Icons.group_outlined,
      null => Icons.more_horiz_rounded,
    };

/// Жорий тилдаги тугма номлари → контекст (матн айнан тугма номи бўлса).
Map<String, RobotMode> robotModeLabels(BuildContext context) => {
      // Эга 2026-12-23 «бу очилмасин»: «Менга иш керак» ёзилса ҳам тугма билан бир хил — иш контексти.
      for (final e in kRobotModeLabelKeys.entries) context.tr(e.value): e.key,
    };

/// Очилгандан кейинги қисқа хабар матни.
String robotToastText(BuildContext context, RobotOpen o) {
  final place = context.tr(o.placeKey);
  if (o.title != null) return context.trMsg('robot_toast_title', params: {'place': place});
  final q = o.query;
  if (q != null && q.isNotEmpty) {
    return o.target.id == 'services.search'
        ? context.trMsg('robot_toast_services', params: {'query': q})
        : context.trMsg('robot_toast_search', params: {'place': place, 'query': q});
  }
  return context.trMsg('robot_toast_open', params: {'place': place});
}

/// Қурилмада юкланган СМ таксономиясидан гуруҳлар (тармоқсиз); йўқ — `null` (фақат бозорлар).
RobotSmIndex? robotSmIndexPeek() {
  try {
    final t = smTaxonomyPeek();
    return t == null || t.categories.isEmpty ? null : RobotSmIndex.fromTaxonomy(t);
  } catch (e) {
    debugPrint('[Robot] ROBOT_SM_INDEX_UNAVAILABLE: $e');
    return null;
  }
}

/// Танлов FOOD City / Супермаркетга олиб борадими (кейинги гапда «қаердан?» қайта сўралмайди).
bool robotChoiceIsSm(RobotChoice c) =>
    const {'sm.group', 'supermarket.home', 'food_city.home'}.contains(c.open?.target.id);

/// Танловдан кейинги суҳбат контексти (эга 2026-12-23: жавоб кейинги гапда эсда қолади).
RobotMode? robotModeAfterChoice(RobotChoice c) {
  final id = c.open?.target.id;
  if (id == 'services.search' || id == 'jobs.home' || id == 'demand.composer') return RobotMode.service;
  return switch (c.intent) {
    RobotIntent.sell => RobotMode.sell,
    RobotIntent.need => RobotMode.buy,
    RobotIntent.offer || RobotIntent.hire || RobotIntent.rentOut => RobotMode.announce,
    null => null,
  };
}

/// Пастда 2 сониялик хабар (намуна: тўқ, роботча белгиси билан). Илова даражасидаги [ScaffoldMessenger] — очилган
/// янги экран устида кўринади.
void showAvaHelperToast(BuildContext context, String text) {
  final m = ScaffoldMessenger.maybeOf(context);
  if (m == null) return;
  m.hideCurrentSnackBar();
  m.showSnackBar(SnackBar(
    key: const ValueKey('ava_helper_toast'),
    duration: const Duration(seconds: 2),
    behavior: SnackBarBehavior.floating,
    backgroundColor: _kToast,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    content: Row(children: [
      const Icon(Icons.smart_toy_outlined, color: Colors.white, size: 18),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13))),
    ]),
  ));
}

/// Ёзиш майдони (намуна: оқ, тўқ сариқ ҳошия, юбориш тугмаси). Бўш матн юборилмайди.
class AvaHelperInput extends StatefulWidget {
  const AvaHelperInput({super.key, required this.hintKey, required this.onSubmit, this.fieldKey});

  final String hintKey;
  final ValueChanged<String> onSubmit;
  final Key? fieldKey;

  @override
  State<AvaHelperInput> createState() => _AvaHelperInputState();
}

class _AvaHelperInputState extends State<AvaHelperInput> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _send() {
    final t = _c.text.trim();
    if (t.isEmpty) return;
    _c.clear();
    widget.onSubmit(t);
  }

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: AvaLight.brand, width: 1.5),
    );
    return TextField(
      key: widget.fieldKey,
      controller: _c,
      minLines: 1,
      maxLines: 3,
      maxLength: 200,
      textInputAction: TextInputAction.send,
      onSubmitted: (_) => _send(),
      style: const TextStyle(fontSize: 15, color: _kInk),
      decoration: InputDecoration(
        counterText: '',
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        hintText: context.tr(widget.hintKey),
        hintStyle: const TextStyle(color: _kHint, fontSize: 14),
        prefixIcon: const Icon(Icons.chat_bubble_outline_rounded, color: AvaLight.brand, size: 20),
        suffixIcon: IconButton(
          key: const ValueKey('robot_nav_send'),
          tooltip: context.tr('robot_nav_send'),
          icon: const Icon(Icons.arrow_circle_up_rounded, color: AvaLight.brand, size: 28),
          onPressed: _send,
        ),
        border: border,
        enabledBorder: border,
        focusedBorder: border,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
    );
  }
}

/// Катта тугма (2×2 тўр ва янги фойдаланувчи блоки): тўқ сариқ ҳошия, белги ва ном; катта шрифтда баландлашади.
class _BigTile extends StatelessWidget {
  const _BigTile({required this.tileKey, required this.icon, required this.label, required this.onTap});

  final Key tileKey;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: _kTile,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: _kBorder, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: tileKey,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 84),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(icon, color: _kTileIcon, size: 26),
                const SizedBox(height: 8),
                Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _kInk, height: 1.25)),
              ]),
            ),
          ),
        ),
      );
}

Widget _tileRow(Widget a, Widget b) => IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: a),
        const SizedBox(width: 9),
        Expanded(child: b),
      ]),
    );

/// Робот варағининг биринчи блоки: савол, изоҳ, ёзиш майдони, 2×2 тугма. [showTitle] `false` — янги фойдаланувчи
/// блокидаги «Бошқа ёрдам» ичида (савол у ерда бор).
class AvaHelperBlock extends StatelessWidget {
  const AvaHelperBlock({super.key, required this.onMode, required this.onText, this.showTitle = true});

  final ValueChanged<RobotMode> onMode;
  final ValueChanged<String> onText;
  final bool showTitle;

  Widget _tile(BuildContext context, RobotMode m) => _BigTile(
        tileKey: ValueKey('robot_mode_btn_${m.name}'),
        icon: kRobotModeIcons[m]!,
        label: context.tr(kRobotModeLabelKeys[m]!),
        onTap: () => onMode(m),
      );

  Widget _row(BuildContext context, RobotMode a, RobotMode b) => _tileRow(_tile(context, a), _tile(context, b));

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('robot_nav_block'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showTitle) ...[
          Text(context.tr('robot_nav_title'),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: _kInk)),
          const SizedBox(height: 2),
          Text(context.tr('robot_nav_lead'), style: const TextStyle(fontSize: 13.5, color: _kText)),
          const SizedBox(height: 10),
        ],
        AvaHelperInput(fieldKey: const ValueKey('robot_nav_input'), hintKey: 'robot_nav_hint', onSubmit: onText),
        const SizedBox(height: 11),
        _row(context, RobotMode.sell, RobotMode.buy),
        const SizedBox(height: 9),
        _row(context, RobotMode.announce, RobotMode.service),
        // Эга 2026-12-23: 5-тугма «Менга иш керак» — бутун эни (иш қидирувчи ўз хизматини эълон қилади).
        const SizedBox(height: 9),
        _tile(context, RobotMode.job),
      ],
    );
  }
}

/// Янги фойдаланувчи блоки (эга 2026-12-23 «Маъқул, 7 кун етарли»): «Сизга AVA'ни таништирайми ёки эълон берасизми?»,
/// [AVA'ни таништир] (мавжуд тур) ва [Эълон бераман] («Эълон бермоқчиман» оқими); остида «Бошқа ёрдам ▾» — одатий
/// блок (ёзиш майдони ва 4 тугма) очилади.
class AvaHelperNewUserBlock extends StatefulWidget {
  const AvaHelperNewUserBlock({
    super.key,
    required this.onTour,
    required this.onAnnounce,
    required this.onMode,
    required this.onText,
  });

  final VoidCallback onTour;
  final VoidCallback onAnnounce;
  final ValueChanged<RobotMode> onMode;
  final ValueChanged<String> onText;

  @override
  State<AvaHelperNewUserBlock> createState() => _AvaHelperNewUserBlockState();
}

class _AvaHelperNewUserBlockState extends State<AvaHelperNewUserBlock> {
  // Эга 2026-12-23 «нега келишганимиздай Маҳсулот сотаман тугмаси йўқ?»: 4 тугма «Бошқа ёрдам» ичига ЯШИРИЛМАЙДИ —
  // савол + [AVA'ни таништир] + доим кўринадиган ёзиш майдони ва 4 тугма («Эълон бермоқчиман» шулар ичида).
  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('robot_new_block'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.tr('robot_new_title'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: _kInk)),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            key: const ValueKey('robot_new_tour'),
            style: OutlinedButton.styleFrom(
              foregroundColor: _kAccent,
              side: const BorderSide(color: Color(0xFFFFC56B), width: 1.5),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            icon: const Icon(Icons.explore_outlined, size: 20),
            label: Text(context.tr('robot_new_tour'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            onPressed: widget.onTour,
          ),
        ),
        const SizedBox(height: 10),
        AvaHelperBlock(showTitle: false, onMode: widget.onMode, onText: widget.onText),
      ],
    );
  }
}

class _Msg {
  const _Msg.me(this.text)
      : me = true,
        ready = true,
        params = const {},
        paramKeys = const {},
        chips = const [],
        choices = const [],
        places = const [];
  const _Msg.robot(this.text,
      {this.ready = false,
      this.params = const {},
      this.paramKeys = const {},
      this.chips = const [],
      this.choices = const [],
      this.places = const []})
      : me = false;

  final bool me;

  /// Савол матнидаги `{word}`; [paramKeys] — тил калити билан (`{market}`).
  final Map<String, String> params;
  final Map<String, String> paramKeys;

  /// Робот матни — тил калити; [ready] — тайёр матн (очилгандан кейинги хабар).
  final String text;
  final bool ready;

  /// Тайёр сўзлар (тил калитлари) — босилса ёзилгандек.
  final List<String> chips;
  final List<RobotChoice> choices;

  /// Тушунмаганда — бозор ва бўлимлар.
  final List<RobotOpen> places;
}

/// Тўлиқ экран «AVA ёрдамчиси». [mode] — варақда босилган тугма; [initialText] — варақда ёзилган матн.
/// [resolver], [open], [reportUnknown] — тест учун (сукут: актив луғат, [AvaAgentRuntime.navigator],
/// [RobotUnknownReporter.report]).
class AvaHelperScreen extends StatefulWidget {
  const AvaHelperScreen({
    super.key,
    this.mode,
    this.initialText,
    this.resolver,
    this.open,
    this.reportUnknown,
    this.smIndex,
  });

  /// СМ гуруҳлари манбаи (сукут [robotSmIndexPeek]; [resolver] берилса — ишлатилмайди).
  final RobotSmIndex? Function()? smIndex;

  final RobotMode? mode;
  final String? initialText;
  final RobotResolver? resolver;
  final Future<bool> Function(BuildContext context, AvaTarget target)? open;
  final void Function(String text)? reportUnknown;

  @override
  State<AvaHelperScreen> createState() => _AvaHelperScreenState();
}

class _AvaHelperScreenState extends State<AvaHelperScreen> {
  final _scroll = ScrollController();
  final _msgs = <_Msg>[];
  RobotMode? _mode;
  RobotAsk? _pending;
  RobotResolver? _resolver;
  bool _opening = false;

  /// Суҳбатда FOOD City / Супермаркет танланган — кейинги маҳсулотда «қаердан?» сўралмайди.
  bool _preferSm = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.mode;
    final m = _mode;
    if (m != null) _msgs.add(_modePrompt(m));
    _resolver = widget.resolver;
    if (_resolver == null) {
      unawaited(RobotDictionary.load().then((d) {
        if (!mounted) return;
        setState(() => _resolver = RobotResolver(d, sm: (widget.smIndex ?? robotSmIndexPeek)()));
        _startText();
      }, onError: (Object e) {
        // Луғат ўқилмади — тушунмадим жавоби ва бўлимлар (экран бўш қолмасин).
        if (mounted) setState(() => _msgs.add(_Msg.robot('robot_unknown', places: kRobotUnknownChoices)));
      }));
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _startText());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _startText() {
    final t = widget.initialText?.trim() ?? '';
    if (t.isNotEmpty && mounted) _submit(t);
  }

  _Msg _modePrompt(RobotMode m) => _Msg.robot(
        _kModeAskKeys[m]!,
        chips: kRobotModeChips[m] ?? const [],
        choices: m == RobotMode.announce ? kRobotAnnounceChoices : const [],
      );

  void _add(_Msg m) {
    setState(() => _msgs.add(m));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  void _submit(String text, {bool echo = true}) {
    final r = _resolver;
    if (r == null) return;
    if (echo) _add(_Msg.me(text));
    final res =
        r.resolveFollowUp(_pending, text, mode: _mode, modeLabels: robotModeLabels(context), preferSm: _preferSm);
    debugPrint('[Robot] action=resolve result=${res.runtimeType}');
    switch (res) {
      case RobotOpen():
        _pending = null;
        final unknown = res.reportText;
        if (unknown != null) (widget.reportUnknown ?? RobotUnknownReporter.report)(unknown);
        unawaited(_openTarget(res));
      case RobotAsk():
        _pending = res;
        _add(_Msg.robot(res.questionKey, params: res.params, paramKeys: res.paramKeys, choices: res.choices));
      case RobotPrompt():
        _pending = null;
        setState(() => _mode = res.mode);
        _add(_modePrompt(res.mode));
      case RobotUnknown():
        _pending = null;
        (widget.reportUnknown ?? RobotUnknownReporter.report)(res.text);
        _add(_Msg.robot('robot_unknown', places: kRobotUnknownChoices));
    }
  }

  Future<void> _openTarget(RobotOpen o) async {
    if (_opening) return;
    _opening = true;
    try {
      final ok = await (widget.open ?? AvaAgentRuntime.navigator.open)(context, o.target);
      debugPrint('[Robot] action=open target=${o.target.id} result=${ok ? 'ok' : 'fail'}');
      if (!ok || !mounted) return;
      if (const {'sm.group', 'supermarket.home', 'food_city.home'}.contains(o.target.id)) _preferSm = true;
      final text = robotToastText(context, o);
      showAvaHelperToast(context, text);
      _add(_Msg.robot(text, ready: true));
    } finally {
      _opening = false;
    }
  }

  /// Чип: «Менга иш керак»да — дарҳол хизмат эълони (сарлавҳа — шу касб; «Бошқа» — сарлавҳасиз); бошқа контекстда —
  /// ёзилгандек.
  void _onChip(String key) {
    final label = context.tr(key);
    if (_mode != RobotMode.job) {
      _submit(label);
      return;
    }
    _pending = null;
    _add(_Msg.me(label));
    unawaited(_openTarget(robotJobAd(key == kRobotJobOtherChip ? '' : label)));
  }

  String _choiceLabel(RobotChoice c) =>
      c.label ?? (c.labelParams.isEmpty ? context.tr(c.labelKey) : context.trMsg(c.labelKey, params: c.labelParams));

  void _choose(RobotChoice c) {
    _pending = null;
    final m = robotModeAfterChoice(c);
    if (m != null) setState(() => _mode = m);
    if (robotChoiceIsSm(c)) _preferSm = true;
    final retext = c.retext;
    if (retext != null) {
      if (c.label != null) {
        // «Шуни назарда тутдингизми?» — тузатилган матн ёзилгандек.
        _submit(retext);
      } else {
        // Кейинги қадам (масалан [Сотиб оламан] → «қаердан?»): тугма номи — фойдаланувчи жавоби.
        _add(_Msg.me(_choiceLabel(c)));
        _submit(retext, echo: false);
      }
      return;
    }
    _add(_Msg.me(_choiceLabel(c)));
    unawaited(_openTarget(c.open!));
  }

  Widget _bubble(_Msg m) {
    final params = {...m.params, for (final e in m.paramKeys.entries) e.key: context.tr(e.value)};
    final text = m.ready ? m.text : (params.isEmpty ? context.tr(m.text) : context.trMsg(m.text, params: params));
    final bubble = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: m.me ? AvaLight.brand : Colors.white,
        border: Border.all(color: m.me ? AvaLight.brand : _kBorder, width: 1.5),
        borderRadius: m.me
            ? const BorderRadius.only(
                topLeft: Radius.circular(16),
                topRight: Radius.circular(16),
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(4))
            : const BorderRadius.only(
                topLeft: Radius.circular(16),
                topRight: Radius.circular(16),
                bottomLeft: Radius.circular(4),
                bottomRight: Radius.circular(16)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 14,
          height: 1.45,
          color: m.me ? _kOnBrand : _kInk,
          fontWeight: m.me ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.5),
      child: Row(
        mainAxisAlignment: m.me ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!m.me) ...[
            const AvaRobot(size: 30, animate: false, dropShadow: false),
            const SizedBox(width: 8),
          ],
          Flexible(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 300), child: bubble)),
        ],
      ),
    );
  }

  Widget _chip(String label, VoidCallback onTap, Key key) => Material(
        color: _kChip,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _kChipInk)),
          ),
        ),
      );

  Widget _option(RobotChoice c, int i) => Padding(
        padding: const EdgeInsets.only(left: 38, top: 8),
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: _kOptBorder, width: 1.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('robot_choice_$i'),
            onTap: () => _choose(c),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(children: [
                Icon(_choiceIcon(c), color: _kAccent, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(_choiceLabel(c),
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _kInk)),
                ),
              ]),
            ),
          ),
        ),
      );

  List<Widget> _message(_Msg m, bool last) => [
        _bubble(m),
        // Танловлар фақат охирги саволда фаол (эскилари тарихда матн бўлиб қолади).
        if (last && m.chips.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 38, top: 6),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final (i, k) in m.chips.indexed)
                _chip(context.tr(k), () => _onChip(k), ValueKey('robot_chip_$i')),
            ]),
          ),
        if (last && m.places.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 38, top: 6),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final (i, p) in m.places.indexed)
                _chip(context.tr(p.placeKey), () => unawaited(_openTarget(p)), ValueKey('robot_place_$i')),
            ]),
          ),
        if (last)
          for (final (i, c) in m.choices.indexed) _option(c, i),
      ];

  @override
  Widget build(BuildContext context) {
    final mode = _mode;
    final title = mode == null ? 'robot_nav_brand' : _kModeTitleKeys[mode]!;
    final hint = _pending != null ? 'robot_hint_reply' : (mode == null ? 'robot_nav_hint' : _kModeHintKeys[mode]!);
    return Scaffold(
      key: const ValueKey('ava_helper_screen'),
      backgroundColor: _kPage,
      appBar: AppBar(
        backgroundColor: _kPage,
        surfaceTintColor: Colors.transparent,
        foregroundColor: _kInk,
        elevation: 0,
        title: Text(context.tr(title),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _kInk)),
      ),
      body: Column(children: [
        Expanded(
          child: ListView(
            key: const ValueKey('robot_messages'),
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
            children: [
              for (final (i, m) in _msgs.indexed) ..._message(m, i == _msgs.length - 1),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
            child: AvaHelperInput(
              fieldKey: const ValueKey('robot_screen_input'),
              hintKey: hint,
              onSubmit: _submit,
            ),
          ),
        ),
      ]),
    );
  }
}
