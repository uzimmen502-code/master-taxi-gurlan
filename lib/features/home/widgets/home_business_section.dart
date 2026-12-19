import 'package:flutter/material.dart';

import '../../../core/geo/viewport_cells.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../services/location_service.dart';
import '../../business_map/data/business_repository.dart';
import 'ava_section.dart';
import 'home_lazy.dart';

/// Бош саҳифа бўлими «Яқиндаги бизнеслар» (B-7). Дарвоза: `business_map` модули (`HomeModuleGate.showInGrid`).
///
/// Эга 2026-12-06: бош саҳифада ЖОНЛИ ХАРИТА ЙЎҚ (барча платформаларда) — енгил оқ карта: «Яқинингизда N та
/// бизнес» + аввалги изоҳ ва тугмалар («Харитада кўриш», «Бизнесимни қўшиш»). Карта босилса — тўлиқ бизнес харитаси.
///
/// Ўқиш (37-банд): бўлим яратилганда БИТТА `count()` сўрови, тингловчи йўқ, ҳужжатлар юкланмайди —
/// [BusinessRepository.countInCells], аввалги белгилар сўрови билан бир хил `geohash4` катаклари (GPS атрофи
/// ±[gpsSpanDeg]). GPS фақат рухсат АЛЛАҚАЧОН берилган бўлса ([LocationService.getCoordsIfAllowed] — бош экранда
/// рухсат сўралмайди). Жой йўқ, сон 0, хато ёки офлайн — сон ЙЎҚ («яқинингизда» дейилмайди), фақат изоҳ; сўров ҳам
/// жой бўлмаса юборилмайди.
class HomeBusinessSection extends StatefulWidget {
  const HomeBusinessSection({
    super.key,
    required this.onOpenMap,
    required this.onAddMine,
    @visibleForTesting this.locate,
    @visibleForTesting this.countInCells,
  });

  final VoidCallback onOpenMap;
  final VoidCallback onAddMine;

  /// Тест учун: GPS ўрнига.
  final Future<LocationCoords?> Function()? locate;

  /// Тест учун: `count()` сўрови ўрнига ([cells] — [cellsAround] натижаси).
  final Future<int> Function(List<String> cells)? countInCells;

  /// GPS атрофидаги ҳудуд (±градус) — аввалги харита белгилари сўрови билан бир хил катаклар.
  static const gpsSpanDeg = 0.02;

  /// GPS атрофидаги `geohash4` катаклари (≤ 4 та); ҳисоблаб бўлмаса — `null`.
  @visibleForTesting
  static List<String>? cellsAround(LocationCoords at) => ViewportCells.forBounds(
        south: at.lat - gpsSpanDeg,
        west: at.lng - gpsSpanDeg,
        north: at.lat + gpsSpanDeg,
        east: at.lng + gpsSpanDeg,
      );

  @override
  State<HomeBusinessSection> createState() => _HomeBusinessSectionState();
}

class _HomeBusinessSectionState extends State<HomeBusinessSection> with HomeLazyStartMixin<HomeBusinessSection> {
  /// Яқиндаги объектлар сони; `null` — номаълум (жой йўқ, 0, хато) — сон кўрсатилмайди.
  int? _nearby;

  /// Санаш — бўлим кўринишга яқинлашганда (эга 2026-12-19, [HomeLazyStartMixin]).
  @override
  void onHomeNear() => _loadCount();

  Future<void> _loadCount() async {
    LocationCoords? at;
    try {
      at = await (widget.locate ?? const LocationService().getCoordsIfAllowed)();
    } catch (e) {
      debugPrint('[HomeBusinessSection] locate: $e');
    }
    // Жой номаълум — «яқинингизда» деб бўлмайди, сўров ҳам йўқ.
    if (at == null || !mounted) return;
    final cells = HomeBusinessSection.cellsAround(at);
    if (cells == null || cells.isEmpty) return;
    try {
      final n = await (widget.countInCells ?? BusinessRepository().countInCells)(cells);
      if (mounted && n > 0) setState(() => _nearby = n);
    } catch (e) {
      // Сон бўлмаса ҳам карта ишлайди; хато фақат логда (25-банд).
      debugPrint('[HomeBusinessSection] HOME_BIZ_COUNT_FAILED: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final radius = BorderRadius.circular(AvaRadius.card);
    final nearby = _nearby;
    return AvaSection(
      moduleId: 'business_map',
      title: context.tr('bizmap_home_title'),
      status: AvaSectionStatus.ready,
      onSeeAll: widget.onOpenMap,
      child: InkWell(
        key: const ValueKey('home_business_card'),
        onTap: widget.onOpenMap,
        borderRadius: radius,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: c.surface, borderRadius: radius, border: Border.all(color: c.line)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(Icons.map_rounded, color: c.brand, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (nearby != null) ...[
                          Text(
                            context.tr('bizmap_home_count').replaceAll('{n}', '$nearby'),
                            key: const ValueKey('home_business_count'),
                            style: AvaText.homeCardTitle.copyWith(color: c.ink),
                          ),
                          const SizedBox(height: 2),
                        ],
                        Text(context.tr('bizmap_home_sub'), style: AvaText.caption.copyWith(color: c.ink3)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // Wrap: тор экранда ва катта шрифтда иккинчи тугма пастга тушади (карточка четидан чиқмайди).
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: widget.onOpenMap,
                    icon: const Icon(Icons.map_outlined, size: 18),
                    label: Text(context.tr('bizmap_open_map')),
                  ),
                  TextButton(
                    onPressed: widget.onAddMine,
                    child: Text(context.tr('bizmap_add_mine')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
