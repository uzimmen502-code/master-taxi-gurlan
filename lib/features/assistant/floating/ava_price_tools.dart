import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../supermarket/data/sm_price_index_repository.dart';
import '../../supermarket/domain/sm_price_index.dart';
import '../../supermarket/domain/sm_taxonomy.dart';
import '../../supermarket/widgets/sm_widgets.dart' show smPricePerUnit;
import 'ava_bubble_controller.dart';

/// Нарх воситалари кўринадиган экранлар (канвас BubbleTools: «Қаерда: Бош саҳифа ва бозорлар», Супермаркет).
const kAvaPriceModules = <String>{AvaBubbleModules.home, AvaBubbleModules.supermarket, AvaBubbleModules.markets};

/// «Бугун арзонлашди» рўйхатида энг кўпи билан.
const kAvaPriceDropsMax = 5;

enum _Tool { drops, regions }

/// Пуфакча мини-варақасидаги нарх воситалари (эга 2026-12-13, «Нарх воситалари» 1-босқич; канвас BubblePrice):
/// * «Бугун нима арзонлашди?» — харидор вилоятида кечагидан арзонлашган гуруҳлар (энг арзон нарх, ▼ %);
/// * «Вилоятларда нарх» — жорий Супермаркет гуруҳи ([groupId]) учун вилоятлар бўйича энг арзон нарх ва таклифлар сони.
///
/// Фақат ҲАҚИҚИЙ маълумот — серверда ҳар кеча ҳисобланган индекс (functions/sm_price_index.js); AI ишлатилмайди,
/// нарх ўйлаб топилмайди, лимит сарфланмайди. Восита фақат маълумот бўлса кўринади («ишламайдиган» тугма йўқ).
/// Ўқишлар: варақа очилганда вилоят ҳужжати (1) ва гуруҳ экранида гуруҳ ҳужжати (1); номлар — восита очилганда.
/// Қатор босилса — [onOpenGroup] (Супермаркетда шу гуруҳ); бошқа вилоят қатори — фақат маълумот (етказиш йўқ).
class AvaPriceTools extends StatefulWidget {
  const AvaPriceTools({
    super.key,
    required this.regionId,
    this.groupId,
    required this.api,
    required this.loadTaxonomy,
    required this.loadRegionNames,
    required this.onOpenGroup,
    this.now,
  });

  /// Харидор вилояти ('' — восита кўрсатилмайди).
  final String regionId;

  /// Жорий Супермаркет гуруҳи (пуфакча мавзуси); `null` — «Вилоятларда нарх» йўқ.
  final String? groupId;
  final SmPriceIndexApi api;

  /// Гуруҳ номлари учун (кешдан ёки 1 ўқиш); хато — `null`.
  final Future<SmTaxonomy?> Function() loadTaxonomy;

  /// Вилоят id → ном (фойдаланувчи тилида); хато — бўш.
  final Future<Map<String, String>> Function(String lang) loadRegionNames;
  final void Function(String groupId) onOpenGroup;

  /// Тест учун (сукут — [DateTime.now]): эски индекс ([SmPriceIndex.isFreshAt]) кўрсатилмайди.
  final DateTime Function()? now;

  @override
  State<AvaPriceTools> createState() => _AvaPriceToolsState();
}

class _AvaPriceToolsState extends State<AvaPriceTools> {
  SmPriceIndex? _region;
  SmPriceIndex? _group;
  bool _loaded = false;
  _Tool? _open;
  SmTaxonomy? _taxonomy;
  Map<String, String>? _regionNames;
  // Номлар бир марта ўқилади (восита биринчи очилганда); иккала восита бир-бирини кутмайди.
  bool _taxRequested = false;
  bool _taxDone = false;
  bool _namesRequested = false;
  bool _namesDone = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final g = widget.groupId;
    final results = await Future.wait([
      widget.regionId.isEmpty
          ? Future<SmPriceIndex?>.value()
          : smPriceIndexOrNull(() => widget.api.loadRegion(widget.regionId), 'region'),
      g == null || g.isEmpty ? Future<SmPriceIndex?>.value() : smPriceIndexOrNull(() => widget.api.loadGroup(g), 'group'),
    ]);
    if (!mounted) return;
    final now = (widget.now ?? DateTime.now)();
    SmPriceIndex? fresh(SmPriceIndex? i, String what) {
      if (i == null || i.isFreshAt(now)) return i;
      debugPrint('[AvaPriceTools] SM_PRICE_INDEX_STALE $what day=${i.day}');
      return null;
    }

    setState(() {
      _region = fresh(results[0], 'region');
      _group = fresh(results[1], 'group');
      _loaded = true;
    });
  }

  List<SmPriceRow> get _drops => _region == null ? const [] : smPriceDrops(_region!, limit: kAvaPriceDropsMax);
  List<SmPriceRow> get _byRegion => _group == null ? const [] : smPriceByRegion(_group!);

  void _select(_Tool t) {
    setState(() => _open = _open == t ? null : t);
    if (_open == null) return;
    if (!_taxRequested) {
      _taxRequested = true;
      _safeTaxonomy().then((v) {
        if (mounted) {
          setState(() {
            _taxonomy = v;
            _taxDone = true;
          });
        }
      });
    }
    if (t == _Tool.regions && !_namesRequested) {
      _namesRequested = true;
      _safeRegionNames(context.contentLang).then((v) {
        if (mounted) {
          setState(() {
            _regionNames = v;
            _namesDone = true;
          });
        }
      });
    }
  }

  Future<SmTaxonomy?> _safeTaxonomy() async {
    try {
      return await widget.loadTaxonomy();
    } catch (e) {
      debugPrint('[AvaPriceTools] SM_TAXONOMY_READ_FAILED: $e');
      return null;
    }
  }

  Future<Map<String, String>> _safeRegionNames(String lang) async {
    try {
      return await widget.loadRegionNames(lang);
    } catch (e) {
      debugPrint('[AvaPriceTools] GEO_REGIONS_READ_FAILED: $e');
      return const {};
    }
  }

  String? _groupName(String id, String lang) => _taxonomy?.group(id)?.name(lang);

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    final drops = _drops;
    final byRegion = _byRegion;
    if (drops.isEmpty && byRegion.isEmpty) return const SizedBox.shrink();
    // Супермаркет чиплари қолипи (sm_group_screen): танланган — бренд ранги, белгисиз, ёзув brandInk.
    final t = context.ava;
    Widget chip(String key, IconData icon, String label, _Tool tool) {
      final on = _open == tool;
      return ChoiceChip(
        key: ValueKey(key),
        avatar: Icon(icon, size: 18, color: on ? t.brandInk : t.ink),
        label: Text(label, style: TextStyle(color: on ? t.brandInk : t.ink)),
        selected: on,
        selectedColor: t.brand,
        showCheckmark: false,
        onSelected: (_) => _select(tool),
      );
    }

    return Padding(
      key: const ValueKey('ava_price_tools'),
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (drops.isNotEmpty)
            chip('ava_price_drops_chip', Icons.trending_down_rounded, context.tr('ava_price_drops_q'), _Tool.drops),
          if (byRegion.isNotEmpty)
            chip('ava_price_regions_chip', Icons.map_outlined, context.tr('ava_price_regions_q'), _Tool.regions),
        ]),
        if (_open == _Tool.drops) _card(context, _dropsBody(context, drops)),
        if (_open == _Tool.regions) _card(context, _regionsBody(context, byRegion)),
      ]),
    );
  }

  Widget _card(BuildContext context, Widget child) => Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(14),
        ),
        child: child,
      );

  Widget _loading() => const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))),
      );

  Widget _dropsBody(BuildContext context, List<SmPriceRow> drops) {
    final lang = context.contentLang;
    if (!_taxDone) return _loading();
    // Номсиз гуруҳ (таксономия ўқилмади / гуруҳ ўчирилган) — кўрсатилмайди: хом id фойдаланувчига чиқмасин.
    final named = [for (final r in drops) if (_groupName(r.groupId, lang) != null) r];
    if (named.isEmpty) {
      return Text(context.tr('ava_price_none'), key: const ValueKey('ava_price_none'));
    }
    final low = _region!;
    return Column(key: const ValueKey('ava_price_drops_card'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(context.tr('ava_price_drops_title'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
      const SizedBox(height: 4),
      for (final (i, r) in named.indexed)
        _row(
          key: ValueKey('ava_price_drop_$i'),
          title: _groupName(r.groupId, lang)!,
          sub: low.isLowData(r) ? context.tr('ava_price_low_data') : null,
          value: smPricePerUnit(context, r.price, r.unit),
          badge: '▼ ${r.dropPercent}%',
          badgeColor: const Color(0xFF15803D),
          onTap: () => widget.onOpenGroup(r.groupId),
        ),
      const SizedBox(height: 4),
      Text(context.tr('ava_price_drops_note'), style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700)),
    ]);
  }

  Widget _regionsBody(BuildContext context, List<SmPriceRow> rows) {
    final lang = context.contentLang;
    if (!_taxDone || !_namesDone) return _loading();
    final g = _group!;
    final groupName = _groupName(g.id, lang);
    // «Энг арзон» — маълумоти етарли вилоятлар ичида биринчиси (рўйхат арзонидан қимматига).
    final cheapest = rows.where((r) => !g.isLowData(r)).map((r) => r.regionId).firstOrNull;
    final mine = widget.regionId;
    return Column(key: const ValueKey('ava_price_regions_card'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
        groupName == null
            ? context.tr('ava_price_regions_title_plain')
            : context.trMsg('ava_price_regions_title', params: {'name': groupName}),
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
      ),
      const SizedBox(height: 4),
      for (final r in rows)
        _row(
          key: ValueKey('ava_price_region_${r.regionId}'),
          title: [
            _regionNames?[r.regionId] ?? r.regionId,
            if (r.regionId == mine) context.tr('ava_price_you'),
          ].join(' · '),
          sub: context.trMsg('ava_price_offers', params: {'count': '${r.count}'}),
          value: g.isLowData(r) ? context.tr('ava_price_low_data') : smPricePerUnit(context, r.price, r.unit),
          badge: r.regionId == cheapest ? context.tr('sm_cheapest_badge') : null,
          badgeColor: const Color(0xFFB45309),
          // Бошқа вилоятдан етказиш йўқ — фақат ўз вилояти қатори Супермаркетни очади.
          onTap: r.regionId == mine ? () => widget.onOpenGroup(g.id) : null,
        ),
      const SizedBox(height: 4),
      Text(
        context.trMsg('ava_price_regions_note', params: {'date': _dayLabel(g.day)}),
        style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
      ),
    ]);
  }

  /// YYYY-MM-DD → «14.12» (бўш/бузуқ — '').
  static String _dayLabel(String day) {
    final m = RegExp(r'^\d{4}-(\d{2})-(\d{2})$').firstMatch(day);
    return m == null ? '' : '${m.group(2)}.${m.group(1)}';
  }

  Widget _row({
    required Key key,
    required String title,
    String? sub,
    required String value,
    String? badge,
    Color? badgeColor,
    VoidCallback? onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
              if (sub != null) Text(sub, style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
            if (badge != null)
              Text(badge, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: badgeColor)),
          ]),
          if (onTap != null) Icon(Icons.chevron_right_rounded, size: 18, color: Colors.grey.shade600),
        ]),
      ),
    );
  }
}
