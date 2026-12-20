import 'package:flutter/material.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_names.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules, AvaBubbleScope;
import '../../assistant/guide/ava_guide.dart';
import '../../business_map/domain/business.dart';
import '../../business_map/domain/business_subtypes.dart';
import '../../business_map/screens/my_businesses_screen.dart';
import '../data/factories_repository.dart';
import '../domain/factory_profile.dart';
import 'factory_page_screen.dart';

/// «Заводлар, фабрикалар, цехлар» (эга 2026-11-28; ном ва филтрлар 2026-11-29): бизнес харитасидаги `manufacturing`
/// объектлари — ҳудуд ҳалқалари бўйича (туман → вилоят → Республика), ҳар ҳалқада тасдиқланганлар олдинда, кейин
/// янгилари. Тепада қидирув ва гуруҳ чиплари (завод / фабрика / цех / ҳунармандчилик — мослик PROPOSED); пастда
/// «Яна кўрсатиш» (ҳар босишда +[pageSize], 60 тадан кўп завод ҳам кўринади).
/// Заводни қўшиш — мавжуд «Менинг бизнесим» (тури «Ишлаб чиқариш»).
class FactoriesScreen extends StatefulWidget {
  const FactoriesScreen({super.key, this.load, this.loadPage, this.pageSize = 60});

  /// Тест учун (саҳифасиз).
  @visibleForTesting
  final Future<List<Business>> Function()? load;

  /// Тест учун: [limit] гача (саҳифалаш).
  @visibleForTesting
  final Future<List<Business>> Function(int limit)? loadPage;

  final int pageSize;

  @override
  State<FactoriesScreen> createState() => _FactoriesScreenState();
}

class _FactoriesScreenState extends State<FactoriesScreen> {
  late int _limit = widget.pageSize;
  late Future<List<Business>> _future = _open();
  List<Business> _last = const [];
  bool _loadingMore = false;
  String _query = '';
  FactoryKind? _kind;

  @override
  void initState() {
    super.initState();
    // Бўлим йўриқномаси (эга 2026-12-20, G2): ① тур чиплари ② «Заводимни қўшиш» (қидирув — таништирувда эмас).
    avaGuideEnter(context, AvaGuideSections.factories, actions: {AvaGuideActions.add: _addMine});
  }

  Future<List<Business>> _open() {
    final custom = widget.load;
    if (custom != null) return custom();
    final page = widget.loadPage;
    if (page != null) return page(_limit);
    final a = GeoContext.active;
    return FactoriesRepository().fetchRings(districtId: a.districtId, regionId: a.regionId, limit: _limit);
  }

  /// Ҳалқа тўлиқ келди — яна бўлиши мумкин.
  bool get _hasMore => widget.load == null && _last.length >= _limit;

  Future<void> _more() async {
    setState(() {
      _loadingMore = true;
      _limit += widget.pageSize;
    });
    try {
      final next = await _open();
      if (!mounted) return;
      setState(() {
        _future = Future.value(next);
        _loadingMore = false;
      });
    } catch (e) {
      debugPrint('[Factories] FACTORIES_MORE_FAILED: $e');
      if (mounted) {
        setState(() {
          _limit -= widget.pageSize;
          _loadingMore = false;
        });
      }
    }
  }

  Widget _filters(BuildContext context) {
    final c = context.ava;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          key: const ValueKey('factory_search'),
          onChanged: (v) => setState(() => _query = v),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: context.tr('factory_search_hint'),
            prefixIcon: const Icon(Icons.search),
            isDense: true,
            filled: true,
            fillColor: c.surface,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 8),
        AvaGuideSpot(
          id: AvaGuideSpots.fcKinds,
          radius: 12,
          child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: const ValueKey('factory_kind_all'),
                label: Text(context.tr('factory_kind_all')),
                selected: _kind == null,
                onSelected: (_) => setState(() => _kind = null),
              ),
            ),
            for (final k in FactoryKind.values)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  key: ValueKey('factory_kind_${k.name}'),
                  label: Text(context.tr(k.labelKey)),
                  selected: _kind == k,
                  onSelected: (_) => setState(() => _kind = _kind == k ? null : k),
                ),
              ),
          ]),
        ),
        ),
      ]),
    );
  }

  void _addMine() =>
      Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const MyBusinessesScreen()));

  /// Корхона саҳифаси; йўриқнома (G2) — шу саҳифада: ёзиш/қўнғироқ, тасдиқланган белги (ҳар бири бир марта).
  void _openPage(Business b) {
    final route = MaterialPageRoute<void>(builder: (_) => FactoryPageScreen(business: b));
    Navigator.of(context).push<void>(route);
    avaGuideTip(context, AvaGuideSections.factories, AvaGuideTriggers.fcPage, route: route);
    if (showsVerifiedProducerBadge(b)) {
      avaGuideTip(context, AvaGuideSections.factories, AvaGuideTriggers.fcVerified, route: route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return AvaBubbleScope(module: AvaBubbleModules.factories, child: Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: Text(context.tr('factory_title')),
        actions: [
          AvaGuideSpot(
            id: AvaGuideSpots.fcAdd,
            radius: 24,
            child: IconButton(
              key: const ValueKey('factory_add_mine'),
              tooltip: context.tr('factory_add_mine'),
              icon: const Icon(Icons.add_business_rounded),
              onPressed: _addMine,
            ),
          ),
        ],
      ),
      body: FutureBuilder<List<Business>>(
        future: _future,
        builder: (ctx, snap) {
          if (snap.hasError) {
            debugPrint('[Factories] FACTORIES_LOAD_FAILED: ${snap.error}');
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(ctx.tr('factory_load_error'), key: const ValueKey('factory_error')),
                TextButton(
                  onPressed: () => setState(() => _future = _open()),
                  child: Text(ctx.tr('home_section_retry')),
                ),
              ]),
            );
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          _last = snap.data!;
          if (_last.isEmpty) {
            avaGuideTip(ctx, AvaGuideSections.factories, AvaGuideTriggers.fcEmpty,
                actions: {AvaGuideActions.add: _addMine});
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Text(ctx.tr('factory_empty'), key: const ValueKey('factory_empty'), textAlign: TextAlign.center),
              ),
            );
          }
          final list = filterFactories(_last, query: _query, kind: _kind);
          if (list.isEmpty && _kind != null) {
            avaGuideTip(ctx, AvaGuideSections.factories, AvaGuideTriggers.fcFilterEmpty);
          }
          final lang = ctx.contentLang;
          return Column(children: [
            _filters(ctx),
            Expanded(
              child: list.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Text(ctx.tr('factory_filter_empty'),
                            key: const ValueKey('factory_filter_empty'), textAlign: TextAlign.center),
                      ),
                    )
                  : ListView.separated(
                      key: const ValueKey('factory_list'),
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                      itemCount: list.length + (_hasMore ? 1 : 0),
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        if (i == list.length) {
                          return Center(
                            child: _loadingMore
                                ? const Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator())
                                : OutlinedButton(
                                    key: const ValueKey('factory_more'),
                                    onPressed: _more,
                                    child: Text(ctx.tr('factory_more')),
                                  ),
                          );
                        }
                        final b = list[i];
                        final district = GeoNames.district(b.districtId, lang);
                        final subtype = b.subtype.isEmpty ? '' : BusinessSubtypes.display(b.subtype, lang, category: b.category);
                        return Card(
                          key: ValueKey('factory_card_${b.id}'),
                          margin: EdgeInsets.zero,
                          child: ListTile(
                            leading: Icon(b.category.icon, color: b.category.color),
                            title: Row(children: [
                              Flexible(child: Text(b.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                              if (showsVerifiedProducerBadge(b)) ...[
                                const SizedBox(width: 6),
                                Icon(Icons.verified_rounded, size: 18, color: c.ok, key: ValueKey('factory_verified_${b.id}')),
                              ],
                            ]),
                            subtitle: Text(
                              [if (subtype.isNotEmpty) subtype, if (district.isNotEmpty) district].join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => _openPage(b),
                          ),
                        );
                      },
                    ),
            ),
          ]);
        },
      ),
    ));
  }
}
