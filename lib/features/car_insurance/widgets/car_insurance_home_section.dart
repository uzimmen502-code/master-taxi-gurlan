import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/theme/app_theme.dart';
import '../../home/home_module_gate.dart';
import '../../home/widgets/home_lite_cards.dart';
import '../car_insurance_service.dart';
import '../screens/car_insurance_screen.dart';

/// Эга расми (2026-11-28, 32.webp дан 400×267 webp; ўзгарса — `_v2`).
const kCarInsuranceCardImage = 'assets/images/services/card_car_insurance_v1.webp';

/// Бош саҳифа карточкаси id (`home_lite_card_car_insurance`) ВА «Ҳудудлар ва хизматлар» модул ID'си
/// (`kKnownModuleIds`, эга 2026-12-06).
const kCarInsuranceHomeCardId = 'car_insurance';

/// Сессия кеши: «телефон|фаол туман» → ҳолат (37-банд: ҳар бош саҳифа очилишида callable эмас). Туман калитда —
/// сервер `available` модул ҳолатини фаол туман бўйича беради (эга 2026-12-06), туман алмашса қайта сўралади.
final Map<String, Future<InsuranceState>> _stateCache = {};

/// Охирги МУВАФФАҚИЯТЛИ олинган ҳолат (кеш тозаланса ҳам қолади) — экран дарҳол чизилиши учун
/// ([CarInsuranceScreen.initialState], аудит 12-07). Экран барибир янгисини сўрайди.
final Map<String, InsuranceState> _lastKnown = {};

@visibleForTesting
void resetCarInsuranceStateCache() {
  _stateCache.clear();
  _lastKnown.clear();
}

/// Шу телефон ва фаол туман учун охирги маълум ҳолат (бўлмаса `null`).
InsuranceState? carInsuranceLastKnown(String phone) => phone.isEmpty ? null : _lastKnown[_cacheKey(phone)];

String _cacheKey(String phone) => '$phone|${ServiceConfigHolder.moduleGeoField['geoDistrictId'] ?? ''}';

/// Шу телефоннинг барча туманлар бўйича кеши (ариза/тўловдан кейин ҳолат ўзгаради).
void _dropPhone(String phone) => _stateCache.removeWhere((k, _) => k.startsWith('$phone|'));

/// Ҳолат (кешли). Хато — «мавжуд эмас» (карточка кўринмайди), кеш тозаланади.
Future<InsuranceState> carInsuranceStateCached(
  String phone, {
  CarInsuranceService? service,
  Future<InsuranceState> Function()? loader,
  bool refresh = false,
}) {
  if (phone.isEmpty) return Future.value(InsuranceState.unavailable);
  if (refresh) _dropPhone(phone);
  final key = _cacheKey(phone);
  return _stateCache.putIfAbsent(key, () async {
    try {
      final s = await (loader?.call() ?? (service ?? CarInsuranceService()).myState());
      _lastKnown[key] = s;
      return s;
    } catch (e) {
      debugPrint('[CarInsurance] INSURANCE_STATE_FAILED: $e');
      _stateCache.remove(key);
      return InsuranceState.unavailable;
    }
  });
}

/// Бош саҳифа ДАРВОЗАСИ: `insuranceGetMyState.available` — сервер босқичи (`insurance_config/main.stage`
/// off/internal/pilot/public, сукут OFF) ВА модул `car_insurance` фаол туман учун очиқ (эга 2026-12-06; созлама
/// йўқ — очиқ). Кешли; хато → `false`.
Future<bool> carInsuranceHomeVisible(String phone, {Future<InsuranceState> Function()? loader, bool refresh = false}) async =>
    (await carInsuranceStateCached(phone, loader: loader, refresh: refresh)).available;

/// «Эълон ва хизматлар» учун карточка маълумоти (жойлаш — бош саҳифа layout'и; кўрсатишдан олдин
/// [carInsuranceHomeVisible] текширилсин). [onReturn] — экрандан қайтгач (масалан, дарвозани янгилаш).
HomeLiteCardData carInsuranceHomeCard(BuildContext context, {required String phone, VoidCallback? onReturn}) =>
    HomeLiteCardData(
      id: kCarInsuranceHomeCardId,
      // Сарлавҳа — бош экран ва админ «Ҳудудлар ва хизматлар» учун ягона жадвалдан (эга 2026-12-06).
      title: context.tr(kHomeAdsServicesCardTitleKeys[kCarInsuranceHomeCardId]!),
      caption: context.tr('ins_home_caption'),
      imagePath: kCarInsuranceCardImage,
      fit: HomeLiteImageFit.cover,
      onTap: () async {
        // Модул «Тез кунда»/«Ҳамкорлик» (ёки сессия кешидан кейин ёпилган) — бошқа карточкалар каби хабар.
        if (!HomeModuleGate.canOpen(kCarInsuranceHomeCardId)) {
          HomeModuleGate.onTapBlocked(context, kCarInsuranceHomeCardId);
          return;
        }
        await openCarInsurance(context, phone);
        _dropPhone(phone);
        onReturn?.call();
      },
    );

Future<void> openCarInsurance(BuildContext context, String phone, {CarInsuranceService? service}) =>
    openCarInsuranceWith(Navigator.of(context), phone, service: service);

/// Push ва бошқа контекстсиз жойлар учун. Сессияда ҳолат аввал олинган бўлса — экран у билан дарҳол чизилади.
Future<void> openCarInsuranceWith(NavigatorState nav, String phone, {CarInsuranceService? service}) =>
    nav.push(MaterialPageRoute<void>(
      builder: (_) => CarInsuranceScreen(phone: phone, service: service, initialState: carInsuranceLastKnown(phone)),
    ));

/// «Менинг машинам» экранидаги қатор: суғурта муддати + «Автомобил суғуртаси» га ўтиш (мавжуд бўлса).
class CarInsuranceAutoHubTile extends StatefulWidget {
  const CarInsuranceAutoHubTile({super.key, required this.phone, this.loader});
  final String phone;
  final Future<InsuranceState> Function()? loader;

  @override
  State<CarInsuranceAutoHubTile> createState() => _CarInsuranceAutoHubTileState();
}

class _CarInsuranceAutoHubTileState extends State<CarInsuranceAutoHubTile> {
  late Future<InsuranceState> _state = carInsuranceStateCached(widget.phone, loader: widget.loader);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<InsuranceState>(
      future: _state,
      builder: (context, snap) {
        final s = snap.data;
        if (s == null || !s.available) return const SizedBox.shrink();
        final left = insuranceDaysLeft(s.expiresOn, DateTime.now());
        final soon = left != null && left <= 4;
        return Card(
          key: const ValueKey('auto_hub_insurance'),
          margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: Icon(Icons.shield_outlined, color: AppColors.primary, size: 30),
            title: Text(context.tr('ins_title'), style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(
              s.expiresOn.isEmpty
                  ? context.tr('ins_expiry_none')
                  : context.tr('ins_autohub_until').replaceAll('{date}', insuranceDisplayDate(s.expiresOn)),
              style: soon ? TextStyle(color: Colors.red.shade700, fontWeight: FontWeight.w600) : null,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await openCarInsurance(context, widget.phone);
              if (mounted) setState(() => _state = carInsuranceStateCached(widget.phone, loader: widget.loader, refresh: true));
            },
          ),
        );
      },
    );
  }
}
