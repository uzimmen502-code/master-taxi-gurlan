import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/platform_product.dart';
import '../../../repositories/platform_products_repository.dart';
import '../../../repositories/user_repository.dart';
import '../../../shared/car/car_edit_dialog.dart';
import '../../ads/widgets/market_grid.dart';
import '../../car_insurance/widgets/car_insurance_home_section.dart';
import '../../car_insurance/widgets/car_insurance_offer_prompt.dart';
import '../../ads/widgets/platform_market_card.dart';
import '../../markets/domain/market_taxonomy.dart' show kAutoPartsCategory;
import '../../markets/open_market.dart';
import '../incentive_offers_flow.dart';
import '../incentive_service.dart';
import '../widgets/ava_service_center_card.dart';

/// «Менинг машинам» (аввалги «Авто шина» белгиси, эга 2026-11-02):
/// машина маълумоти · AVA бонуси (туркумлар бўйича) · AVA сервис (устунлик) · AVA дўконидаги
/// машина маҳсулотлари (шина, мой, аккумулятор, суғурта …). Бонус фақат AVA дўконида сарфланади —
/// ҳисоб серверда (`placeOrderPostPaid`), бу экран фақат кўрсатади.
const List<String> kAutoHubCategories = ['tire', 'oil', 'battery', 'insurance'];

/// Экрандаги маҳсулотлар: фаол, нархи бор, рағбат туркуми белгиланган.
/// [category] бўш — барча машина туркумлари.
List<PlatformProduct> autoHubProducts(List<PlatformProduct> all, String category) {
  return [
    for (final p in all)
      if (p.active &&
          p.price > 0 &&
          p.incentiveCategory.isNotEmpty &&
          (category.isEmpty || p.incentiveCategory == category))
        p,
  ];
}

/// Грант харитасидаги ҳужжат ID калити — [autoHubBonusSummary] амалдаги муддатни шу бўйича топади.
const kAutoHubGrantIdKey = '__grantId';

/// Грант қолдиқлари туркумлар бўйича йиғилган (фаол ва муддати ўтмаган).
///
/// [overrides] — сервер берган АМАЛДАГИ муддат (grantId →, `getMyIncentiveExpiry`; эга 2026-12-25 «тўхтатилган кунлар
/// қайтарилсин»): шу грантлар учун сақланган `expiresAt` ўрнига ишлатилади; `frozen` (сарф тўхтаган) грант ёнмайди.
/// Бўш (чақирув хато ёки ҳали келмаган) — сақланган қиймат (эски хулқ).
@visibleForTesting
({Map<String, int> byCategory, DateTime? nearestExpiry}) autoHubBonusSummary(
  List<Map<String, dynamic>> grants,
  DateTime now, {
  Map<String, IncentiveExpiryOverride> overrides = const {},
}) {
  final by = <String, int>{};
  DateTime? nearest;
  for (final g in grants) {
    if (g['status'] != 'active') continue;
    final exp = g['expiresAt'];
    var expAt = exp is Timestamp ? exp.toDate() : (exp is DateTime ? exp : null);
    final o = overrides[g[kAutoHubGrantIdKey]];
    final frozen = o?.frozen == true;
    if (o != null && (frozen || o.expiresAt != null)) expAt = o.expiresAt;
    if (!frozen && (expAt == null || !expAt.isAfter(now))) continue;
    final buckets = g['buckets'];
    if (buckets is! Map) continue;
    var added = false;
    for (final e in buckets.entries) {
      final v = e.value is num ? (e.value as num).toInt() : 0;
      if (v <= 0) continue;
      by['${e.key}'] = (by['${e.key}'] ?? 0) + v;
      added = true;
    }
    if (added && expAt != null && (nearest == null || expAt.isBefore(nearest))) nearest = expAt;
  }
  return (byCategory: by, nearestExpiry: nearest);
}

class AutoHubScreen extends StatefulWidget {
  const AutoHubScreen({super.key, required this.uid, this.initialCategory = '', this.openPartsMarket});

  /// Телефон (исталган формат) — ичида `canonicalPhoneId`.
  final String uid;
  final String initialCategory;

  /// Тест учун: «Мошина бозори → Эҳтиёт қисмлар» (бўлмаса openMarket(context, 'auto', parts)).
  final Future<void> Function(BuildContext context)? openPartsMarket;

  @override
  State<AutoHubScreen> createState() => _AutoHubScreenState();
}

class _AutoHubScreenState extends State<AutoHubScreen> {
  final _service = IncentiveService();
  late String _category =
      kAutoHubCategories.contains(widget.initialCategory) ? widget.initialCategory : '';
  late Future<Map<String, String>?> _car;
  /// Фақат рағбат туркумли товарлар (аудит 12-07: аввал бутун каталог — 2000 тагача ҳужжат — ўқиларди).
  late final Future<List<PlatformProduct>> _products = PlatformProductsRepository().fetchWithIncentiveCategory();

  /// `incentive_grants` оқими state'да — ҳар қайта чизишда (туркум чипи, машина таҳрири) listener қайта
  /// очилмасин (аудит 12-07).
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _grants = FirebaseFirestore.instance
      .collection('incentive_grants')
      .where('uid', isEqualTo: _phone)
      .where('status', isEqualTo: 'active')
      .snapshots();
  /// Фаол (тепада кўрсатилган) туманнинг AVA Сервис маркази; йўқ бўлса — диспетчер телефони.
  late final Future<AvaServiceInfo> _avaService = loadAvaServiceInfo();
  late Future<List<IncentiveOffer>> _offers;

  /// Оилавий бонус грантларининг амалдаги муддати (grantId →). Бўш — ҳали келмаган ёки чақирув хато: сақланган
  /// `expiresAt` ишлатилади (эски хулқ).
  Map<String, IncentiveExpiryOverride> _expiry = const {};

  String get _phone => canonicalPhoneId(widget.uid);

  @override
  void initState() {
    super.initState();
    _car = UserRepository().getCarInfo(_phone);
    _offers = _loadOffers();
    _loadExpiry();
  }

  Future<void> _loadExpiry() async {
    try {
      final m = await _service.myExpiry();
      if (mounted) setState(() => _expiry = m);
    } catch (e) {
      debugPrint('[AutoHub] expiry: $e');
    }
  }

  Future<List<IncentiveOffer>> _loadOffers() async {
    try {
      return await _service.myOffers();
    } catch (e) {
      debugPrint('[AutoHub] offers: $e');
      return const [];
    }
  }

  Future<void> _editCar() async {
    final saved = await showCarEditDialog(context, uid: _phone);
    if (saved == true && mounted) {
      setState(() {
        _car = UserRepository().getCarInfo(_phone);
        _offers = _loadOffers();
      });
      // Машина рағбати (суғурта кампанияси, эга 2026-11-28): бонус ёки мой дастури — кампания бўлса.
      await maybeOfferCarInsuranceIncentive(context, _phone);
    }
  }

  Future<void> _takeBonus(IncentiveOffer o) async {
    await IncentiveOffersFlow.offerCar(context, _phone, o, service: _service);
    if (mounted) {
      setState(() {
        _car = UserRepository().getCarInfo(_phone);
        _offers = _loadOffers();
      });
      _loadExpiry(); // янги грант олинган бўлиши мумкин
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('auto_hub_title')),
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.onPrimary,
      ),
      body: FutureBuilder<List<PlatformProduct>>(
        future: _products,
        builder: (context, snap) {
          final all = snap.data ?? const <PlatformProduct>[];
          final items = autoHubProducts(all, _category);
          final catalog = autoHubProducts(all, '');
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: _carCard(context)),
              // Суғурта муддати + «Автомобил суғуртаси» (эга 2026-11-28; сервер босқичи ёпиқ бўлса — йўқ).
              SliverToBoxAdapter(child: CarInsuranceAutoHubTile(phone: _phone)),
              SliverToBoxAdapter(child: _bonusCard(context)),
              SliverToBoxAdapter(child: _serviceCard(context)),
              SliverToBoxAdapter(child: _partsMarketEntry(context)),
              SliverToBoxAdapter(child: _chips(context)),
              if (snap.connectionState != ConnectionState.done)
                const SliverToBoxAdapter(
                  child: Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                )
              else if (items.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      context.tr('auto_hub_empty'),
                      key: const ValueKey('auto_hub_empty'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey.shade700),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  sliver: SliverLayoutBuilder(
                    builder: (context, c) {
                      const spacing = 10.0;
                      final cell = (c.crossAxisExtent - spacing) / 2;
                      return SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: spacing,
                          crossAxisSpacing: spacing,
                          mainAxisExtent: MarketGridMetrics.cellExtent(context, cell),
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (_, i) => PlatformMarketCard(product: items[i], catalog: catalog),
                          childCount: items.length,
                        ),
                      );
                    },
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _section({required Widget child, Key? key}) => Card(
        key: key,
        margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Padding(padding: const EdgeInsets.all(14), child: child),
      );

  Widget _carCard(BuildContext context) {
    return FutureBuilder<Map<String, String>?>(
      future: _car,
      builder: (context, snap) {
        final car = snap.data;
        final model = (car?['carModel'] ?? '').trim();
        final plate = (car?['carPlate'] ?? '').trim();
        final color = (car?['carColor'] ?? '').trim();
        final has = model.isNotEmpty;
        return _section(
          key: const ValueKey('auto_hub_car'),
          child: Row(
            children: [
              Icon(Icons.directions_car_filled, size: 34, color: AppColors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      has ? model : context.tr('auto_hub_car_none'),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                    ),
                    if (has && (plate.isNotEmpty || color.isNotEmpty))
                      Text(
                        [plate, color].where((s) => s.isNotEmpty).join(' · '),
                        style: TextStyle(color: Colors.grey.shade700),
                      ),
                  ],
                ),
              ),
              TextButton(
                key: const ValueKey('auto_hub_car_edit'),
                onPressed: _editCar,
                child: Text(context.tr(has ? 'auto_hub_car_edit' : 'auto_hub_car_add')),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _bonusCard(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _grants,
      builder: (context, gs) {
        final summary = autoHubBonusSummary(
          [for (final d in gs.data?.docs ?? const []) {...d.data(), kAutoHubGrantIdKey: d.id}],
          DateTime.now(),
          overrides: _expiry,
        );
        return FutureBuilder<List<IncentiveOffer>>(
          future: _offers,
          builder: (context, os) {
            final steps = planIncentiveSteps(os.data ?? const []);
            final offer = steps.carOffers.isNotEmpty
                ? steps.carOffers.first
                : (steps.autoClaim.isNotEmpty ? steps.autoClaim.first : null);
            if (summary.byCategory.isEmpty && offer == null) return const SizedBox.shrink();
            final exp = summary.nearestExpiry;
            return _section(
              key: const ValueKey('auto_hub_bonus'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.card_giftcard, color: AppColors.primary),
                      const SizedBox(width: 8),
                      Text(context.tr('auto_hub_bonus_title'),
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                    ],
                  ),
                  if (summary.byCategory.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final e in summary.byCategory.entries)
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text('${_catLabel(context, e.key)}: ${formatPrice(e.value)}'),
                          ),
                      ],
                    ),
                    if (exp != null)
                      Text(
                        context.tr('auto_hub_bonus_until').replaceAll('{date}', _day(exp.toLocal())),
                        style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700),
                      ),
                  ],
                  if (offer != null) ...[
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      key: const ValueKey('auto_hub_take_bonus'),
                      onPressed: () => _takeBonus(offer),
                      icon: const Icon(Icons.redeem),
                      label: Text(context
                          .tr('auto_hub_take_bonus')
                          .replaceAll('{amount}', formatPrice(offer.amount))),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// AVA сервис — биринчи ўринда (эга 2026-11-02: «устунлик АВА сервисга йўналтиришга»).
  /// Карта — умумий [AvaServiceCenterCard] (Мошина бозори «Эҳтиёт қисмлар» таби ҳам ишлатади).
  Widget _serviceCard(BuildContext context) => AvaServiceCenterCard(info: _avaService);

  /// «Мошина бозори → Эҳтиёт қисмлар» (9-босқич, эга 2026-11-15): одамлар сотаётган эҳтиёт қисмлар.
  Widget _partsMarketEntry(BuildContext context) {
    return Card(
      key: const ValueKey('auto_hub_parts_market'),
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: Icon(Icons.car_repair, color: AppColors.primary, size: 30),
        title: Text(context.tr('auto_hub_parts_market'), style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(context.tr('auto_hub_parts_market_sub')),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => (widget.openPartsMarket ?? _openPartsMarket)(context),
      ),
    );
  }

  static Future<void> _openPartsMarket(BuildContext context) =>
      openMarket(context, 'auto', initialCategory: kAutoPartsCategory);
  Widget _chips(BuildContext context) {
    final cats = ['', ...kAutoHubCategories];
    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        children: [
          for (final c in cats)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                key: ValueKey('auto_hub_cat_${c.isEmpty ? 'all' : c}'),
                label: Text(c.isEmpty ? context.tr('auto_hub_all') : _catLabel(context, c)),
                selected: _category == c,
                onSelected: (_) => setState(() => _category = c),
              ),
            ),
        ],
      ),
    );
  }

  static String _day(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  String _catLabel(BuildContext context, String key) {
    if (key == 'any') return context.tr('auto_hub_bucket_any');
    if (kAutoHubCategories.contains(key)) return context.tr('auto_cat_$key');
    return key;
  }
}
