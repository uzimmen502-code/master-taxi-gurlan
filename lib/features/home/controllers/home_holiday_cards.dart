import 'package:flutter/foundation.dart';

import '../../supermarket/data/holiday_repository.dart';
import '../../supermarket/domain/sm_holiday.dart';

/// Бош саҳифадаги «Байрам саватчаси» карточкаси ҳолати (эга 2026-11-26). Кўриниш қоидалари — `sm_holiday.dart`
/// (тоза, тестланади). «Яқинларингиз туғилган кунини қўшинг» шартли карточкаси олиб ташланди (эга 2026-12-26:
/// оила бўлими «барчага доимий кўринсин» → шартсиз `family` карточкаси, `home_lite_cards.dart`) — шу билан ҳар бош
/// экран очилишидаги қариндошлар санаш ўқиши (`relatives/{uid}/people`, ≤ 6 ҳужжат) ҳам йўқ.
@immutable
class HomeHolidayState {
  const HomeHolidayState({
    this.holiday = false,
    this.bonusActive = false,
    this.market,
  });

  static const none = HomeHolidayState();

  /// Байрам саватчаси очиқми (супермаркет рухсати + сервер каталоги).
  final bool holiday;

  /// «Яқинлар» бонус дастури фаол ва шу фойдаланувчига тегишли (сервер `NOT_ENOUGH_RELATIVES` жавоби).
  final bool bonusActive;

  /// Бозор мақсадли фаол байрам (Қурбон ҳайит → Мол бозори) — супермаркет рухсатига БОҒЛИҚ ЭМАС (эга 2026-11-28).
  /// [holiday] (саватча)га таъсир қилмайди.
  final HolidayOccasion? market;

  @override
  bool operator ==(Object other) =>
      other is HomeHolidayState &&
      other.holiday == holiday &&
      other.bonusActive == bonusActive &&
      other.market?.id == market?.id &&
      other.market?.target?.market == market?.target?.market;

  @override
  int get hashCode => Object.hash(holiday, bonusActive, market?.id, market?.target?.market);

  HomeHolidayState withMarket(HolidayOccasion? m) =>
      HomeHolidayState(holiday: holiday, bonusActive: bonusActive, market: m);
}

/// Ҳолатни йиғади. Тармоқ хатоси — карточка кўрсатилмайди (хавфсиз томон).
///
/// Аудит H5 (2026-12-07): «3 қариндош → бонус» дастури серверда ЁПИЛГАН (эга 2026-11-28, ўрнига family_links) —
/// `claimRelativesBonus` доим `PROGRAM_REPLACED` қайтаради (`functions/holiday.js`), яъни прогресс ҳеч қачон
/// чиқмасди. Бош саҳифа уни ҳар сессияда бекорга чақирарди (callable, совуқ ишга тушиш) — чақирув олиб ташланди,
/// [HomeHolidayState.bonusActive] доим `false` (қурилмадаги эски белгилар билан мослик учун майдон қолди).
class HomeHolidayCards {
  HomeHolidayCards({
    Future<bool> Function()? holidayCheck,
    Future<HolidayOccasion?> Function()? marketCheck,
  })  : _holidayCheck = holidayCheck,
        _marketCheck = marketCheck;

  final Future<bool> Function()? _holidayCheck;
  final Future<HolidayOccasion?> Function()? _marketCheck;

  /// Саватча ([_basket], супермаркет рухсати керак) ва бозор мақсадли байрам (рухсатсиз) — алоҳида; бирининг хатоси
  /// иккинчисини яширмайди.
  Future<HomeHolidayState> resolve({required bool smOpenable}) async {
    final basket = await _basket(smOpenable: smOpenable);
    HolidayOccasion? market;
    try {
      market = await (_marketCheck?.call() ?? holidayMarketAvailable());
    } catch (e) {
      debugPrint('[Home] HOLIDAY_MARKET_CHECK_FAILED: $e');
    }
    return basket.withMarket(market);
  }

  Future<HomeHolidayState> _basket({required bool smOpenable}) async {
    try {
      final ok = await (_holidayCheck?.call() ?? holidayAvailable(smOpenable: smOpenable));
      return ok ? const HomeHolidayState(holiday: true) : HomeHolidayState.none;
    } catch (e) {
      debugPrint('[Home] HOLIDAY_CARDS_FAILED: $e');
      return HomeHolidayState.none;
    }
  }
}
