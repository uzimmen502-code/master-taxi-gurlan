import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/geo/geo_context.dart';
import '../../../core/geo/module_geo_policy.dart' show GeoLevel;
import '../../../core/theme/ava_tokens.dart';
import '../../../models/district_static_map.dart';
import '../../../models/realty_listing.dart';
import '../../../repositories/district_static_map_repository.dart';
import '../../../repositories/realty_repository.dart';
import '../../realty/realty_tabs.dart';
import 'ava_section.dart';

/// 🏠 Бош саҳифадаги «Кўчмас мулк» бўлими.
///
/// Тузилиши эълон бўлимлари билан бир хил (`home_ads_section.dart`):
/// сарлавҳа + ботиқ майдондаги қаторлар. Фарқи — қатор бошидаги нуқта
/// эълон ДАРАЖАСИ рангида (ОДДИЙ яшил, РЕКЛАМА мандарин, СРОЧНО
/// қизил), шунда лента, харита ва бош саҳифада ранг маъноси бир хил
/// бўлади.
///
/// Туман бўйича филтрланади — бош саҳифа бўлимларининг умумий қоидаси.
///
/// Харита тасмаси (эга 2026-12-06): расм серверда туман учун кунига бир марта тайёрланади
/// (`district_static_maps/realty_{districtId}`) — бўлим ҳужжатни БИР МАРТА ўқийди ва кешланган
/// расмни кўрсатади. Аввалги `evStaticMap` сўрови (ҳар фойдаланувчига алоҳида Google сўрови)
/// олиб ташланди. Ҳужжат/расм ҳали йўқ — плейсхолдер, босилса барибир жонли харита.
class HomeRealtySection extends StatefulWidget {
  const HomeRealtySection({
    super.key,
    required this.onOpenAll,
    required this.onOpenMap,
    required this.onOpenListing,
    this.repository,
    this.mapRepository,
  });

  /// Тест учун; берилмаса — стандарт репозиторийлар.
  final RealtyRepository? repository;
  final DistrictStaticMapRepository? mapRepository;

  /// «Барчаси →» — лента экрани.
  final VoidCallback onOpenAll;

  /// Харита расми босилганда — ТЎЛИҚ ЭКРАНЛИ харита. Расмни босган
  /// одам харита кутади, рўйхат эмас (эга қарори, 2026-09-28).
  final VoidCallback onOpenMap;

  final void Function(RealtyListing listing) onOpenListing;

  static const int limit = 10;

  @override
  State<HomeRealtySection> createState() => _HomeRealtySectionState();
}

class _HomeRealtySectionState extends State<HomeRealtySection> {
  late final RealtyRepository _repo = widget.repository ?? RealtyRepository();
  late final DistrictStaticMapRepository _maps =
      widget.mapRepository ?? DistrictStaticMapRepository();
  StreamSubscription<List<RealtyListing>>? _sub;

  AvaSectionStatus _status = AvaSectionStatus.loading;
  List<RealtyListing> _items = const [];

  /// Фаол туман харита расми метаданоти; `null` — ҳали йўқ ёки ўқилмади.
  DistrictStaticMap? _map;

  @override
  void initState() {
    super.initState();
    _listen();
    _loadMap();
  }

  /// Бир марта (listener йўқ): фаол туман — рўйхат билан бир хил ҳудуд.
  Future<void> _loadMap() async {
    final m = await _maps.fetch(
      kind: DistrictStaticMap.kindRealty,
      districtId: GeoContext.active.districtId,
    );
    if (mounted) setState(() => _map = m);
  }

  void _listen() {
    _sub?.cancel();
    if (mounted) setState(() => _status = AvaSectionStatus.loading);
    // Бош саҳифа — фаол туман (аввалги сукут). 2026-11-15 дан `realty` модули сукути Республика ҳалқалари
    // (лента/харита), бош саҳифа бўлими эса ЎЗГАРМАДИ — шунинг учун туман аниқ берилади.
    _sub = _repo
        .watchScoped(GeoScope(level: GeoLevel.district, area: GeoContext.active),
            limit: HomeRealtySection.limit)
        .listen(
      (list) {
        if (!mounted) return;
        setState(() {
          _items = list;
          _status = list.isEmpty
              ? AvaSectionStatus.empty
              : AvaSectionStatus.ready;
        });
      },
      onError: (Object e) {
        debugPrint('[HomeRealty] $e');
        if (mounted) setState(() => _status = AvaSectionStatus.error);
      },
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AvaSection(
      moduleId: 'realty',
      title: context.tr('home_section_realty'),
      status: _status,
      onSeeAll: widget.onOpenAll,
      onRetry: _listen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AvaInsetPanel(
            child: AvaRowPager(
              rowHeight: AvaRowPager.textRowHeight(context),
              onOpenModule: widget.onOpenAll,
              rows: [
                for (final r in _items)
                  HomeRealtyRow(
                    listing: r,
                    onTap: () => widget.onOpenListing(r),
                  ),
              ],
            ),
          ),
          if (_items.isNotEmpty) ...[
            const SizedBox(height: 8),
            _StaticMapStrip(
              map: _map,
              onTap: widget.onOpenMap,
            ),
          ],
        ],
      ),
    );
  }
}

/// Бўлим тагидаги жонсиз харита тасмаси — босилса жонли харита
/// («Кўчмас мулк» экрани) очилади. Расм — сервер тайёрлаган туман расми
/// ([DistrictStaticMap]); йўқ бўлса плейсхолдер.
class _StaticMapStrip extends StatelessWidget {
  const _StaticMapStrip({
    required this.map,
    required this.onTap,
  });

  static const double _height = 140;

  final DistrictStaticMap? map;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final m = map;
    final placeholder = Center(
      key: const ValueKey('home_realty_map_placeholder'),
      child: Icon(Icons.map_outlined, color: c.ink3, size: 28),
    );
    return GestureDetector(
      key: const ValueKey('home_realty_map'),
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AvaRadius.card),
        child: SizedBox(
          height: _height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: c.surface2),
              if (m != null && m.hasImage) ...[
                CachedNetworkImage(
                  imageUrl: m.imageUrl,
                  cacheKey: m.cacheKey,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => placeholder,
                ),
                // «Нуқталар тахминий» — харидор аниқ жой сотиб олинишини
                // шу ердаёқ билсин. Сон — расмдаги пинлар.
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: _Badge(
                    text: '${m.markerCount} ${context.tr('realty_package_objects')}'
                        ' · ${context.tr('realty_map_approx_short')}',
                  ),
                ),
              ] else
                placeholder,
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.surface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.line),
      ),
      child: Text(
        text,
        style: AvaText.caption.copyWith(color: c.ink2),
      ),
    );
  }
}

/// Битта объект қатори — даража рангидаги нуқта + сарлавҳа + нарх.
@visibleForTesting
class HomeRealtyRow extends StatelessWidget {
  const HomeRealtyRow({super.key, required this.listing, required this.onTap});

  final RealtyListing listing;
  final VoidCallback onTap;

  /// Ўнг томон (даража номи + нарх) қатор кенглигининг кўпи билан шу
  /// улушини олади — қолгани сарлавҳага. Аввал нарх қатъий кенгликда эди
  /// ва узун нарх («1 200 000 000 so'm») + «SHOSHILINCH» + 130% шрифтда
  /// тор экранда қатор ташқарисига чиқарди.
  static const double _trailingMaxShare = 0.55;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    // Битта қоида: нуқта, ном ва нарх ранги — харидорга кўринадиган даража
    // (пуллик муддат тугаган бўлса ОДДИЙ).
    final tier = listing.displayTier;
    final tierColor = RealtyTabs.colorFor(tier);
    final strong = AvaText.feedRow.copyWith(
      color: tierColor,
      fontWeight: FontWeight.w700,
    );
    return InkWell(
      onTap: onTap,
      child: LayoutBuilder(
        builder: (context, box) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 6,
              height: 6,
              margin: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(
                color: tierColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                listing.titleOrText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AvaText.feedRow.copyWith(color: c.inkRow),
              ),
            ),
            if (listing.isPromoted || listing.priceText.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: box.maxWidth.isFinite
                      ? box.maxWidth * _trailingMaxShare
                      : double.infinity,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Бош саҳифада ранг изоҳи (лента табы ёки харита
                    // легендаси) йўқ — пуллик даража амалда бўлса унинг
                    // МАВЖУД номи ёзилади («РЕКЛАМА»/«СРОЧНО»,
                    // `RealtyTabs.labelKey`). `RealtyTierBadge` қутиси 14 px
                    // қаторга сиғмайди, шунинг учун матн шаклида.
                    if (listing.isPromoted) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          context.tr(RealtyTabs.labelKey(tier)),
                          key: const ValueKey('home_realty_tier_label'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: strong,
                        ),
                      ),
                    ],
                    if (listing.priceText.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        flex: 2,
                        child: Text(
                          listing.priceText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: strong,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
