import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/geo/geo_context.dart';
import 'home_holiday_cards.dart';

/// Бош экран карточкалари учун охирги маълум ҳолат — телефонда (эга 2026-11-30: «Бош экранда АВА Супермаркет ва
/// Саватча карточкалари кечикиб чиқишини ҳам тузат»). Илова очилганда дарҳол шу ҳолат кўрсатилади, сервер жавоби
/// (`getSupermarketAccess`, `getHolidayCatalog` …) келгач янгиланади ва сақланади.
///
/// ФАҚАТ кўрсатиш учун: буюртма, нарх ва рухсат барибир серверда текширилади. Белги фаол туман бўйича — бошқа
/// туманга ўтилса ишлатилмайди (сервер жавобини кутади).
class HomeCardHints {
  HomeCardHints._();

  static const _kSm = 'home_hint_sm_allowed_v1';
  static const _kBasket = 'home_hint_basket_v1';
  static const _kInsurance = 'home_hint_insurance_v1';

  static String _smDistrict = '';
  static bool _sm = false;
  static String _basketDistrict = '';
  static HomeHolidayState? _basket;
  static String _insDistrict = '';
  static bool _ins = false;

  static String get _district => GeoContext.active.districtId;

  /// Илова ишга тушганда (runApp'дан олдин) — фақат SharedPreferences.
  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final sm = (p.getString(_kSm) ?? '').split('|');
      if (sm.length == 2) {
        _smDistrict = sm[0];
        _sm = sm[1] == '1';
      }
      final b = (p.getString(_kBasket) ?? '').split('|');
      if (b.length == 4) {
        _basketDistrict = b[0];
        _basket = HomeHolidayState(holiday: b[1] == '1', birthdays: int.tryParse(b[2]) ?? 0, bonusActive: b[3] == '1');
      }
      final ins = (p.getString(_kInsurance) ?? '').split('|');
      if (ins.length == 2) {
        _insDistrict = ins[0];
        _ins = ins[1] == '1';
      }
    } catch (_) {
      // Белги йўқ — сервер жавоби кутилади (аввалги хатти-ҳаракат).
    }
  }

  /// Супермаркет карточкаси охирги марта рухсат этилганми (шу туманда).
  static bool get smAllowed => _smDistrict.isNotEmpty && _smDistrict == _district && _sm;

  /// Саватча ҳолати (шу туманда); йўқ — `null`.
  static HomeHolidayState? get basket => _basketDistrict.isNotEmpty && _basketDistrict == _district ? _basket : null;

  /// «Машинангизни суғурталанг» карточкаси охирги марта кўринганми (шу туманда).
  static bool get insurance => _insDistrict.isNotEmpty && _insDistrict == _district && _ins;

  static Future<void> saveInsurance(bool available) async {
    final d = _district;
    if (d.isEmpty) return;
    _insDistrict = d;
    _ins = available;
    try {
      await (await SharedPreferences.getInstance()).setString(_kInsurance, '$d|${available ? 1 : 0}');
    } catch (_) {}
  }

  static Future<void> saveSm(bool allowed) async {
    final d = _district;
    if (d.isEmpty) return;
    _smDistrict = d;
    _sm = allowed;
    try {
      await (await SharedPreferences.getInstance()).setString(_kSm, '$d|${allowed ? 1 : 0}');
    } catch (_) {}
  }

  static Future<void> saveBasket(HomeHolidayState s) async {
    final d = _district;
    if (d.isEmpty) return;
    _basketDistrict = d;
    _basket = HomeHolidayState(holiday: s.holiday, birthdays: s.birthdays, bonusActive: s.bonusActive);
    try {
      await (await SharedPreferences.getInstance())
          .setString(_kBasket, '$d|${s.holiday ? 1 : 0}|${s.birthdays}|${s.bonusActive ? 1 : 0}');
    } catch (_) {}
  }

  /// Тест учун.
  static void resetForTest() {
    _smDistrict = '';
    _sm = false;
    _basketDistrict = '';
    _basket = null;
    _insDistrict = '';
    _ins = false;
  }
}
