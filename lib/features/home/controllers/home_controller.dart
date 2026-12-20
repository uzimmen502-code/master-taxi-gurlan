import 'dart:async';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/utils/formatters.dart';
import '../../../services/user_role_sync.dart';
import '../../dating/services/dating_youth_promo_service.dart';

/// Бош экран controller'и — фойдаланувчи, интернет, бир марталик agro promo.
class HomeController extends ChangeNotifier {
  /// [roleSync] / [autoInit] — фақат тест учун (Firebase'сиз); сукут — ҳозирги [UserRoleSync] ва тўлиқ `_init`.
  HomeController({
    Future<String> Function()? roleSync,
    bool autoInit = true,
  }) : _roleSync = roleSync ?? (() => UserRoleSync().syncToPreferences()) {
    if (autoInit) _init();
  }

  final Future<String> Function() _roleSync;

  /// Шу ишга туширишда бош экран роль синхронини бошладими (splash остида). Бошлаган бўлса splash'дан кейинги
  /// такрорий синхрон (`main.dart` `_deferredMobileBootstrap`) ортиқча `users/{id}` ўқиши бўларди (V1, эга 2026-12-20).
  static bool _roleSyncStarted = false;

  /// Splash'дан кейин роль синхрони керакми: онбординг ўтган ВА бош экран уни ҳали бошламаган (кириш тиклаш, ҳудуд
  /// танлаш экранлари — аввалгидек).
  static bool needsDeferredRoleSync(bool onboardingDone) => onboardingDone && !_roleSyncStarted;

  @visibleForTesting
  static void debugResetRoleSyncStarted() => _roleSyncStarted = false;

  /// Охирги `_loadUser` чақируви — эскироқ (секинроқ) синхрон натижаси янгисининг устига ёзмасин.
  int _loadGen = 0;

  // UI qatlami `user_default_name` ni ko'rsatadi; bu yerda offline fallback.
  String name = '';
  String gender = 'male';
  String phone = '';
  /// SharedPreferences `user_role` — UI учун (асл рuxсат Firestore / rules).
  String role = 'user';
  bool hasInternet = true;

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  bool _disposed = false;

  /// Биринчи 3 кун ичида (биринчи ўрнатиш кунидан) бир марталик
  /// агро-промо диалогини кўрсатиш сигнали. UI подпиёса бўлади.
  final _agroPromoController = StreamController<void>.broadcast();
  Stream<void> get onAgroPromo => _agroPromoController.stream;

  String agroPromoBodyKey = 'agro_promo_body';
  String agroPromoExtraKey = '';

  Future<void> _init() async {
    await _loadUser();
    await _initConnectivity();
    await _maybeFireAgroPromo();
    await DatingYouthPromoService.maybeShowOnAppOpen();
  }

  /// V1 (эга 2026-12-20, splash тезлиги): телефон/исм/жинс қурилмадан ДАРҲОЛ — ҳамён оқими, исм, ўқилмаганлар,
  /// ҳайдовчи роллари роль синхронини (сервер-биринчи `users/{id}` ўқиши, 1+ RTT) кутмайди. Роль фақат сервер
  /// синхронидан ([UserRoleSync]); у тугагач prefs қайта ўқилади (синхрон пайтида кириш/профил ёзган бўлса — шу ютади).
  /// Ҳуқуқ серверда — бу ердаги қийматлар фақат кўрсатиш/йўналтириш учун.
  Future<void> _loadUser() async {
    final gen = ++_loadGen;
    final prefs = await SharedPreferences.getInstance();
    if (_applyDeviceUser(prefs) && !_disposed) notifyListeners();
    _roleSyncStarted = true;
    final syncedRole = await _roleSync();
    if (gen != _loadGen) return;
    role = syncedRole;
    _applyDeviceUser(prefs);
    if (!_disposed) notifyListeners();
  }

  /// Қурилмадаги фойдаланувчи майдонлари; ўзгарган бўлса `true`.
  bool _applyDeviceUser(SharedPreferences prefs) {
    final n = (prefs.getString('user_name') ?? '').trim();
    final g = prefs.getString('user_gender') ?? 'male';
    final p = phoneDigits(prefs.getString('user_phone') ?? '');
    final changed = n != name || g != gender || p != phone;
    name = n;
    gender = g;
    phone = p;
    return changed;
  }

  /// Бош саҳифада «Админ панели» — `ProfileScreen` билан бир xил мантик.
  bool get isAdminOrSuperadmin =>
      role == 'admin' || role == 'superadmin';

  /// Профил экранидан қайтгандан кейин — балки исм ўзгарган.
  Future<void> refreshUser() => _loadUser();

  Future<void> _initConnectivity() async {
    final initial = await Connectivity().checkConnectivity();
    _updateConnectivity(initial);
    _connSub = Connectivity().onConnectivityChanged.listen(_updateConnectivity);
  }

  void _updateConnectivity(List<ConnectivityResult> results) {
    hasInternet = results.any((r) => r != ConnectivityResult.none);
    if (!_disposed) notifyListeners();
  }

  /// «📢 Янгилик» агро-промо ойнаси ВАҚТИНЧА ўчиқ (эга, 2026-10-26: «вақтинчалик қўздан яшир»).
  /// Қайта ёқиш — `true`. Ўчиқ пайтда ҳеч нарса ёзилмайди (кунлик белги ҳам), қайта ёқилганда аввалгидек ишлайди.
  static const agroPromoEnabled = false;

  /// Биринчи ўрнатишдан 3 кун ичида, кунига бир марта.
  Future<void> _maybeFireAgroPromo() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final installMs =
        prefs.getInt('first_install_ms') ?? now.millisecondsSinceEpoch;
    await prefs.setInt('first_install_ms', installMs);
    // Ўрнатиш санаси ёзилгандан КЕЙИН: қайта ёқилганда эски фойдаланувчи «янги» бўлиб қолмасин.
    if (!agroPromoEnabled) return;
    final first = DateTime.fromMillisecondsSinceEpoch(installMs);
    final dayDiff =
        now.difference(DateTime(first.year, first.month, first.day)).inDays;
    if (dayDiff < 0 || dayDiff > 2) return;

    final key = '${now.year}-${now.month}-${now.day}';
    final sentKey = prefs.getString('promo_daily_key') ?? '';
    if (sentKey == key) return;
    await prefs.setString('promo_daily_key', key);

    agroPromoBodyKey = 'agro_promo_body';
    agroPromoExtraKey =
        Random().nextDouble() < 0.55 ? 'agro_promo_offer_extra' : '';
    _agroPromoController.add(null);
  }

  /// Соатга қараб салом.
  String greeting({
    String night = 'Яхши тун',
    String morning = 'Хайрли тонг',
    String day = 'Хайрли кун',
    String evening = 'Хайрли оқшом',
  }) {
    final h = DateTime.now().hour;
    if (h < 6) return night;
    if (h < 12) return morning;
    if (h < 17) return day;
    if (h < 21) return evening;
    return night;
  }

  /// Жинсга кўра мурожаат.
  String honorificName() {
    if (gender == 'female') return 'Опажон $name';
    return 'Биродарим $name';
  }

  @override
  void dispose() {
    _disposed = true;
    _connSub?.cancel();
    _agroPromoController.close();
    super.dispose();
  }
}
