import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/utils/formatters.dart';
import '../../../core/utils/user_error.dart';
import '../../intercity_taxi/driver/intercity_driver_resume.dart';
import '../../qr_login/services/qr_web_auth.dart';
import '../../../models/user_model.dart';
import '../../../models/order_model.dart';
import '../../../models/trip_model.dart';
import '../../../models/user_address.dart';
import '../../../repositories/driver_repository.dart';
import '../../../repositories/marshrut_driver_repository.dart';
import '../../../repositories/orders_repository.dart';
import '../../../repositories/trips_repository.dart';
import '../../../repositories/provider_presence_repository.dart';
import '../../../repositories/device_binding_repository.dart';
import '../../../repositories/user_repository.dart';
import '../../../services/device_fingerprint_service.dart';
import '../../../services/fcm_service.dart';
import '../../../services/location_service.dart';
import '../../../services/profile_photo_storage.dart';
import '../../../services/user_role_sync.dart';
import '../../../utils/locale_utils.dart';
import '../../relatives/services/tree_service.dart';
import '../../tv_market/services/tv_owner_name.dart';

/// ProfileScreen uchun butun holatni boshqaradigan ChangeNotifier.
///
/// UI bilan ma'lumot qatlami orasida joylashgan. Screen faqat shu controller'ni
/// kuzatadi — to'g'ridan-to'g'ri Firestore'ga kirmaydi.
class ProfileController extends ChangeNotifier {
  ProfileController({
    required DriverRepository driverRepo,
    required TripsRepository tripsRepo,
    required OrdersRepository ordersRepo,
    required UserRepository userRepo,
    required LocationService locationService,
    MarshrutDriverRepository? marshrutDriverRepo,
  })  : _driverRepo = driverRepo,
        _marshrutDriverRepo = marshrutDriverRepo ?? MarshrutDriverRepository(),
        _tripsRepo = tripsRepo,
        _ordersRepo = ordersRepo,
        _userRepo = userRepo,
        _locationService = locationService;

  final DriverRepository _driverRepo;
  final MarshrutDriverRepository _marshrutDriverRepo;
  final TripsRepository _tripsRepo;
  final OrdersRepository _ordersRepo;
  final UserRepository _userRepo;
  final LocationService _locationService;
  final _fingerprintService = DeviceFingerprintService();
  final _profilePhoto = ProfilePhotoStorage();

  final ImagePicker _picker = ImagePicker();

  // ─── Asosiy maydonlar (SharedPreferences'dan) ──────────────────────
  String name = '';
  String phone = '';
  String gender = 'male';
  String role = 'user';
  String birthDate = '';

  /// `address` — қатор (`displayString`). UI ва эски код учун.
  String address = '';

  /// Структуралaнган манзил — мажбурий 4 майдон + GPS.
  UserAddress structuredAddress = const UserAddress();

  String? imagePath;
  String photoUrl = '';
  String _photoPath = '';
  bool _photoSyncing = false;

  // Mashina ma'lumotlari
  String _carModel = '';
  String _carColor = '';
  String _carPlate = '';
  int _carSeats = 0;
  String taxiType = 'alone';

  String get carModel => _carModel;
  String get carColor => _carColor;
  String get carPlate => _carPlate;
  int get carSeats => _carSeats;
  bool get hasCarInfo =>
      _carModel.isNotEmpty &&
      _carColor.isNotEmpty &&
      _carPlate.isNotEmpty &&
      _carSeats > 0;

  // Haydovchi statistikasi
  double driverRating = 0.0;
  int driverTripCount = 0;
  int driverEarnings = 0;

  // Ro'yxatlar
  List<TripModel> trips = const [];
  List<OrderModel> orders = const [];

  // Holat bayroqlari
  bool isEditing = false;
  bool isSaving = false;
  bool isGpsLoading = false;
  bool ordersLoading = true;
  bool tripsLoading = true;

  String? errorMessage;
  String? successMessage;

  SharedPreferences? _prefs;
  bool _driverOnline = false;

  bool get isDriverOnline => _prefs?.getBool('driver_is_online') ?? _driverOnline;

  String _oldRole = '';
  bool get roleChangedAfterSave => role != _oldRole;

  /// Манзил тўлдирилганми? — қўлдаги мажбурий 3 майдон + GPS координаталари
  /// иккаласи ҳам сақланган. Legacy `address` (string) бу шартни **қониқтирмайди** —
  /// эски фойдаланувчилар янги форматда қайта тўлдиришлари керак.
  bool get hasCompleteAddress => structuredAddress.isComplete;

  /// Қўлдаги 3 майдон тўлдирилганми (GPS шарт эмас). Профилдаги
  /// огоҳлантириш банери шунга қараб кўрсатилади: GPS энди мажбурий
  /// эмас (`AddressEditScreen`да сақлашни бloкламайди), шунинг учун
  /// манзилини киритган фойдаланувчи бекорга безовта қилинмайди.
  /// Буюртма оқимлари (курьер/карта) аввалгидек `isComplete` талаб қилади.
  bool get hasUsableAddress => structuredAddress.hasManualAddress;

  /// UI учун — структурaнli ёки legacy.
  String get addressDisplay {
    if (structuredAddress.hasManualAddress) return structuredAddress.formatted;
    return address;
  }

  /// Охирги [load] тугаган вақт. Кабинет таби тирик сақланади (аудит H9) — қайта танланганда шундан эски бўлсагина
  /// қайта ўқилади ([isStale]).
  DateTime? loadedAt;

  /// Таб қайта танланганда қайта ўқиш чегараси (аввал ҳар ташрифда ўқиларди).
  static const refreshAfter = Duration(minutes: 2);

  bool isStale({DateTime? now}) => loadStale(loadedAt, now: now ?? DateTime.now());

  /// [isStale] нинг соф қисми (тест учун).
  @visibleForTesting
  static bool loadStale(DateTime? loadedAt, {required DateTime now}) =>
      loadedAt == null || now.difference(loadedAt) > refreshAfter;

  /// Профил расми URL'и қурилмада (аудит H10, 2026-12-07): кабинет очилганда расм сервер жавобини кутмасдан
  /// дарҳол (аввал ~1 с бўш доира). Чиқишда бошқа prefs билан бирга тозаланади.
  static const photoUrlPrefKey = 'user_photo_url';

  // ─── Yuklash ────────────────────────────────────────────────────────
  Future<void>? _loadInFlight;

  /// Бир вақтда битта юклаш (тортиб янгилаш, таб қайтиши, таҳрирдан қайтиш бир пайтда бўлса ҳам).
  Future<void> load() => _loadInFlight ??= _load().whenComplete(() => _loadInFlight = null);

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _prefs = prefs;
    _driverOnline = prefs.getBool('driver_is_online') ?? false;
    final localRole = prefs.getString('user_role') ?? 'user';
    // Админ роли қурилмадан ишонч билан олинмайди — сервер тасдиғигача оддий (кейин пастда синхронланади).
    role = UserRoleSync.isPrivileged(localRole) ? 'user' : localRole;
    name = prefs.getString('user_name') ?? '';
    phone = prefs.getString('user_phone') ?? '';
    gender = prefs.getString('user_gender') ?? 'male';
    birthDate = prefs.getString('user_birth_date') ?? '';
    address = prefs.getString('user_address') ?? '';
    imagePath = prefs.getString('profile_image');
    photoUrl = prefs.getString(photoUrlPrefKey) ?? photoUrl;
    taxiType = prefs.getString('taxi_type') ?? 'alone';
    // H10: исм ва расм тармоқни кутмасдан дарҳол (аввал икки кетма-кет сервер ўқишидан кейин).
    notifyListeners();

    // H8 (аудит 2026-12-07): `users/{uid}` БИР марта ўқилади — аввал рол, машина ва манзил учун 3 марта
    // (иккитаси кетма-кет, экранни кутдириб).
    final uid = canonicalPhoneId(phone);
    ({UserModel user, Map<String, dynamic> data})? doc;
    var readFailed = false;
    if (uid.length >= 9) {
      try {
        doc = await _userRepo.getWithData(uid);
      } catch (e) {
        readFailed = true;
        debugPrint('[Profile] PROFILE_USER_READ_FAILED: $e');
      }
    }
    if (doc != null) {
      role = await UserRoleSync.applyToPreferences(prefs, localRole: localRole, firestoreRole: doc.user.role);
    } else if (readFailed || uid.length < 9) {
      // Офлайн/рақамсиз — сервер роли номаълум (аввалги `syncToPreferences` хатодаги натижа билан бир хил).
      role = await UserRoleSync.applyToPreferences(prefs, localRole: localRole, firestoreRole: null);
    } else {
      // Канон ҳужжат йўқ — мерос алиаслар бўйича (аввалги йўл).
      role = await UserRoleSync().syncToPreferences();
    }

    final carFromFirestore = doc == null ? null : UserRepository.carInfoFromData(doc.data);
    if (carFromFirestore != null) {
      _carModel = carFromFirestore['carModel'] ?? '';
      _carColor = carFromFirestore['carColor'] ?? '';
      _carPlate = carFromFirestore['carPlate'] ?? '';
      _carSeats =
          int.tryParse(carFromFirestore['carSeats'] ?? '') ??
              prefs.getInt('car_seats') ??
              0;
    } else {
      _carModel = prefs.getString('car_model') ?? '';
      _carColor = prefs.getString('car_color') ?? '';
      _carPlate = prefs.getString('car_plate') ?? '';
      _carSeats = prefs.getInt('car_seats') ?? 0;
    }
    if (doc != null) await _applyUser(uid, doc.user);
    notifyListeners();

    final tasks = <Future<void>>[];
    if (role == 'driver' && phone.isNotEmpty) {
      tasks.addAll([
        _loadDriverStats(),
        _loadDriverTrips(),
        _syncDriverOnlineFromFirestore(),
      ]);
    } else {
      tasks.addAll([_loadOrders(), _loadUserTrips()]);
    }
    await Future.wait(tasks);
    loadedAt = DateTime.now();
  }

  /// Firestore'дан `users/{uid}` ҳужжатини ўқиб, `structuredAddress`, legacy
  /// `address`, расм, исм ва **`role`** ни синхронлаш (манзил таҳриридан қайтганда — [reloadAddressFromPrefs]).
  ///
  /// Internet йўқ ёки ҳужжат йўқ бўлса — silent fail.
  Future<void> _loadStructuredAddress() async {
    final uid = canonicalPhoneId(phone);
    if (uid.length < 9) return;
    try {
      final user = await _userRepo.getById(uid);
      if (user == null) return;
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      role = await UserRoleSync.applyToPreferences(prefs, localRole: role, firestoreRole: user.role);
      await _applyUser(uid, user);
      notifyListeners();
    } catch (_) {
      // Internet yo'q ёки rules denied — bu yerda silent fail.
    }
  }

  /// Ўқилган `users/{uid}` ни ҳолатга қўллаш: манзил, жинс, расм, туғилган сана, исм.
  ///
  /// Аввал шу ерда `role` ҳам Firestore'га ёзиларди (маҳаллий `courier` ↔ сервер `user`) — `firestore.rules`
  /// `role`ни клиентдан ўзгартиришни рад этади (`notChanged('role')`), шунинг учун ҳар очилишда рад этиладиган
  /// ёзув бўларди (аудит H8, 2026-12-07). Рол энди фақат маҳаллий [UserRoleSync.reconcile] билан мослашади.
  Future<void> _applyUser(String uid, UserModel user) async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    structuredAddress = user.address;
    // Legacy address — agar Firestore'da bo'lsa va SharedPreferences bo'sh
    // bo'lsa — to'ldiramiz (eskи фойдаланувчилар учун).
    if (address.isEmpty && user.addressLegacy.isNotEmpty) {
      address = user.addressLegacy;
    }
    // Жинс — сервердаги қиймат ҳақиқат манбаи (рўйхатда бир марта, кейин админ тасдиғи билан).
    if ((user.gender == 'male' || user.gender == 'female') && user.gender != gender) {
      gender = user.gender;
      unawaited(prefs.setString('user_gender', gender));
    }
    photoUrl = user.photoUrl;
    _photoPath = user.photoPath;
    unawaited(_savePhotoUrlPref(photoUrl));
    unawaited(_migrateLocalPhotoIfNeeded(uid, user));
    if (user.birthDate.isNotEmpty && user.birthDate != birthDate) {
      birthDate = user.birthDate;
      await prefs.setString('user_birth_date', user.birthDate);
    }
    final fromFs = user.name.trim();
    final localLower = name.trim().toLowerCase();
    const fake = {
      'фойдаланувчи',
      'foydalanuvchi',
      'foydalanuvçi', // янги лотин алифбоси (эга 2026-11-19)
      'пользователь',
      'user',
    };
    if (fromFs.isNotEmpty &&
        (name.trim().isEmpty ||
            name.trim().startsWith('@') ||
            fake.contains(localLower))) {
      name = fromFs;
      await prefs.setString('user_name', fromFs);
      unawaited(syncTvPublisherPublicName(fromFs, phone: phone));
    }
  }

  /// Расм URL'и қурилмада ([photoUrlPrefKey]) — фақат ўзгарганда ёзилади.
  Future<void> _savePhotoUrlPref(String url) async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      if ((prefs.getString(photoUrlPrefKey) ?? '') == url) return;
      if (url.isEmpty) {
        await prefs.remove(photoUrlPrefKey);
      } else {
        await prefs.setString(photoUrlPrefKey, url);
      }
    } catch (_) {}
  }

  Future<void> _loadDriverStats() async {
    final uid = canonicalPhoneId(phone);
    final stats = await _driverRepo.getStats(uid);
    if (stats != null) {
      driverRating = stats.rating;
      driverTripCount = stats.ratingCount;
      notifyListeners();
    }
  }

  Future<void> _loadDriverTrips() async {
    try {
      final uid = canonicalPhoneId(phone);
      final list = await _tripsRepo.completedByDriver(uid);
      trips = list;
      driverEarnings = list.fold<int>(0, (acc, t) => acc + t.fare);
    } catch (_) {
      // log qilinishi mumkin
    } finally {
      tripsLoading = false;
      notifyListeners();
    }
  }

  Future<void> _loadUserTrips() async {
    try {
      final aliases = phoneAliases(phone);
      trips = await _tripsRepo.completedByUser(aliases);
    } catch (_) {
    } finally {
      tripsLoading = false;
      notifyListeners();
    }
  }

  Future<void> _loadOrders() async {
    try {
      final aliases = phoneAliases(phone);
      orders = await _ordersRepo.recentByUser(aliases);
    } catch (_) {
    } finally {
      ordersLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshOrders() async {
    ordersLoading = true;
    notifyListeners();
    await _loadOrders();
  }

  /// Address edit экранидан қайтгандан кейин:
  ///   - SharedPreferences'дaги legacy `user_address` ни қайта ўқийди
  ///   - Firestore'дан `structuredAddress` ни **ҳақиқатдан** қайта юклайди
  ///
  /// Bu метод `Navigator.pop` каллер addr-ни ушлай олмаган ҳолатлар (масалан,
  /// AddressGate бошқа окимдан очилган) учун keng tarmoqli fallback.
  Future<void> reloadAddressFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    address = prefs.getString('user_address') ?? '';
    notifyListeners();
    await _loadStructuredAddress();
  }

  /// AddressEditScreen `Navigator.pop(context, address)` қайтарган `UserAddress`
  /// ни тўғридан-тўғри қабул қилиш — Firestore'дан қайта ўқишга hojat yo'q.
  ///
  /// Bu eng tezkor yo'l: ekran allaqachon saqlab bo'lgan, kontroller darhol
  /// state'ни yangiletadi va warning banner yo'qoladi.
  void applyAddress(UserAddress addr) {
    structuredAddress = addr;
    address = addr.formatted;
    notifyListeners();
  }

  // ─── Tahrirlash rejimi ─────────────────────────────────────────────
  void startEditing() {
    isEditing = true;
    notifyListeners();
  }

  void cancelEditing() {
    isEditing = false;
    notifyListeners();
  }

  void setGender(String v) {
    gender = v;
    notifyListeners();
  }

  /// Жинс ўзгартириш сўровини текшириш (соф функция). → хато калити ёки `null`.
  static String? validateGenderRequest(String current, String requested) {
    if (requested != 'male' && requested != 'female') return 'prof_gender_request_failed';
    if (requested == current) return 'prof_gender_same';
    return null;
  }

  /// Жинсни ўзгартириш — тўғридан-тўғри эмас, админ тасдиғи учун сўров (эга 2026-11-03).
  Future<bool> requestGenderChange(String requested) async {
    final err = validateGenderRequest(gender, requested);
    if (err != null) {
      errorMessage = err;
      notifyListeners();
      return false;
    }
    final uid = canonicalPhoneId(phone);
    if (uid.length < 9) {
      errorMessage = 'prof_phone_save_first';
      notifyListeners();
      return false;
    }
    try {
      await _userRepo.requestGenderChange(uid: uid, currentGender: gender, requestedGender: requested);
      successMessage = 'prof_gender_request_sent';
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('[Profile] requestGenderChange: $e');
      errorMessage = 'prof_gender_request_failed';
      notifyListeners();
      return false;
    }
  }

  void setRole(String v) {
    if (UserRoleSync.isPrivileged(v)) return;
    role = v;
    notifyListeners();
  }

  /// Roleni darhol saqlash (chip bosilganda).
  /// Rolени тeзкор сaқлaш — SharedPreferences + Firestore + FCM listener restart.
  ///
  /// Firestore сaқлaш муҳим: `AdminService.isCurrentUserAdmin()` server-side
  /// rolени тeкширaди — фaқaт локaл сaқлaнсa, Админ панелгa киришни рaд этaди.
  Future<void> _syncDriverOnlineFromFirestore() async {
    final uid = canonicalPhoneId(phone);
    if (uid.length < 9) return;
    try {
      final snap =
          await FirebaseFirestore.instance.collection('drivers').doc(uid).get();
      final online = snap.data()?['isOnline'] == true;
      _driverOnline = online;
      await _prefs?.setBool('driver_is_online', online);
      notifyListeners();
    } catch (_) {}
  }

  /// Смена тугатиш — роль `driver` қолади, офлайн (Concept B).
  Future<void> endShift() async {
    final uid = canonicalPhoneId(phone);
    if (uid.length < 9) {
      errorMessage = 'shift_end_error';
      notifyListeners();
      return;
    }
    try {
      await _marshrutDriverRepo.goOffline(uid);
      await _driverRepo.goOffline(uid);
      _driverOnline = false;
      await _prefs?.setBool('driver_is_online', false);
      notifyListeners();
    } catch (e) {
      errorMessage = 'shift_end_error';
      notifyListeners();
    }
  }

  Future<bool> saveCarInfo({
    required String model,
    required String color,
    required String plate,
    required int seats,
  }) async {
    try {
      await _userRepo.saveCarInfo(
        uid: phoneDigits(phone),
        carModel: model,
        carColor: color,
        carPlate: plate,
        carSeats: seats,
      );
      _carModel = model;
      _carColor = color;
      _carPlate = plate;
      _carSeats = seats;
      notifyListeners();
      return true;
    } catch (e) {
      errorMessage = 'error_generic';
      notifyListeners();
      return false;
    }
  }

  Future<void> clearCarInfo() async {
    try {
      final uid = canonicalPhoneId(phoneDigits(phone));
      await _userRepo.clearCarInfo(uid);
      _carModel = '';
      _carColor = '';
      _carPlate = '';
      _carSeats = 0;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('car_model');
      await prefs.remove('car_color');
      await prefs.remove('car_plate');
      await prefs.remove('car_seats');
      notifyListeners();
    } catch (e) {
      errorMessage = 'error_generic';
      notifyListeners();
    }
  }

  Future<bool> quickSaveRole(String v) async {
    if (!isClientAssignableRole(v)) {
      errorMessage = 'prof_admin_role_panel_only';
      notifyListeners();
      return false;
    }
    if (v == 'courier' && role == 'driver') {
      errorMessage = 'prof_driver_to_courier_blocked';
      notifyListeners();
      return false;
    }
    if (UserRoleSync.isPrivileged(role)) {
      errorMessage = 'prof_admin_role_panel_only';
      notifyListeners();
      return false;
    }
    role = v;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('user_role', v);

    var firestoreOk = true;
    final uid = canonicalPhoneId(phone);
    if (uid.length >= 9 &&
        (v == 'courier' || v == 'user')) {
      try {
        await _userRepo.updateProfile(uid: uid, role: v);
      } catch (_) {
        firestoreOk = false;
      }
    }

    try {
      FCMService().stopListeners();
      await FCMService().startListeners();
    } catch (_) {}

    return firestoreOk || v == 'courier';
  }

  Future<bool> save({
    required String newName,
    required String newPhone,
    required String newAddress,
  }) async {
    if (newName.trim().isEmpty) {
      errorMessage = 'prof_name_required';
      notifyListeners();
      return false;
    }

    isSaving = true;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    _oldRole = prefs.getString('user_role') ?? 'user';
    final currentPhone = phone.trim();
    final requestedPhone = newPhone.trim();
    final phoneChanged =
        phoneDigits(requestedPhone) != phoneDigits(currentPhone);

    if (phoneChanged) {
      final currentUid = phoneDigits(currentPhone);
      if (currentUid.length < 9 || phoneDigits(requestedPhone).length < 9) {
        isSaving = false;
        errorMessage = 'ob_phone_required';
        notifyListeners();
        return false;
      }
      await _changePhone(requestedPhone);
      if (errorMessage != null) {
        isSaving = false;
        notifyListeners();
        return false;
      }
      successMessage = 'prof_phone_updated';
    }

    await prefs.setString('user_name', newName.trim());
    unawaited(syncTvPublisherPublicName(newName.trim(), phone: phone));
    if (!phoneChanged) {
      await prefs.setString('user_phone', requestedPhone);
    }
    await prefs.setString('user_gender', gender);
    final roleToSave =
        isClientAssignableRole(role) ? role : 'user';
    if (roleToSave != role) {
      role = roleToSave;
    }
    await prefs.setString('user_role', roleToSave);
    await prefs.setString('user_address', newAddress.trim());

    name = newName.trim();
    if (!phoneChanged) {
      phone = requestedPhone;
    }
    address = newAddress.trim();
    isEditing = false;
    isSaving = false;
    successMessage ??= 'prof_data_saved';
    notifyListeners();

    try {
      await FCMService().refreshToken();
      FCMService().stopListeners();
      await FCMService().startListeners();
    } catch (_) {}

    return true;
  }

  bool _isValidBirthDate(String value) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value.trim());
    if (m == null) return false;
    final y = int.tryParse(m.group(1)!);
    final mo = int.tryParse(m.group(2)!);
    final d = int.tryParse(m.group(3)!);
    if (y == null || mo == null || d == null) return false;
    final now = DateTime.now();
    try {
      final parsed = DateTime(y, mo, d);
      if (parsed.year != y || parsed.month != mo || parsed.day != d) {
        return false;
      }
      if (parsed.isAfter(now)) return false;
      if (parsed.year < 1920) return false;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> saveBirthDateOrRequest(String requestedBirthDate) async {
    final requested = requestedBirthDate.trim();
    if (!_isValidBirthDate(requested)) {
      errorMessage = 'prof_birth_format';
      notifyListeners();
      return false;
    }

    final uid = canonicalPhoneId(phone);
    if (uid.length < 9) {
      errorMessage = 'prof_phone_save_first';
      notifyListeners();
      return false;
    }

    isSaving = true;
    notifyListeners();
    try {
      if (birthDate.trim().isEmpty || birthDate.trim() == requested) {
        await _userRepo.setBirthDateIfEmpty(uid: uid, birthDate: requested);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('user_birth_date', requested);
        birthDate = requested;
        successMessage = 'prof_birth_saved';
      } else {
        await _userRepo.requestBirthDateChange(
          uid: uid,
          currentBirthDate: birthDate,
          requestedBirthDate: requested,
        );
        successMessage = 'prof_change_request_sent';
      }
      return true;
    } on StateError catch (_) {
      await _userRepo.requestBirthDateChange(
        uid: uid,
        currentBirthDate: birthDate,
        requestedBirthDate: requested,
      );
      successMessage = 'prof_change_request_sent';
      return true;
    } catch (e) {
      errorMessage = userErrorKey(e);
      return false;
    } finally {
      isSaving = false;
      notifyListeners();
    }
  }

  // ─── GPS orqali manzil ─────────────────────────────────────────────
  Future<String?> fetchAddressFromGps() async {
    isGpsLoading = true;
    notifyListeners();
    try {
      final addr = await _locationService.getCurrentAddress();
      address = addr;
      return addr;
    } on LocationException catch (e) {
      errorMessage = LocationException.userMessage(e.kind);
      return null;
    } finally {
      isGpsLoading = false;
      notifyListeners();
    }
  }

  // ─── Profil rasmi ──────────────────────────────────────────────────
  Future<void> pickImage(ImageSource source) async {
    final file = await _picker.pickImage(source: source, imageQuality: 80);
    if (file == null) return;
    final uid = canonicalPhoneId(phone);
    if (uid.length < 12) {
      errorMessage = 'addr_err_phone_first';
      notifyListeners();
      return;
    }
    _photoSyncing = true;
    notifyListeners();
    try {
      final dir = await getApplicationDocumentsDirectory();
      final saved = await File(file.path).copy('${dir.path}/profile.jpg');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('profile_image', saved.path);
      imagePath = saved.path;

      final uploaded = await _profilePhoto.upload(userId: uid, image: file);
      final oldPath = _photoPath;
      await _userRepo.updatePhoto(
        uid: uid,
        photoUrl: uploaded.url,
        photoPath: uploaded.path,
      );
      photoUrl = uploaded.url;
      _photoPath = uploaded.path;
      unawaited(_savePhotoUrlPref(photoUrl));
      if (oldPath.isNotEmpty && oldPath != uploaded.path) {
        unawaited(_profilePhoto.deleteByPath(oldPath));
      }
      unawaited(TreeService.ensureMyTree().catchError((_) => <String, dynamic>{}));
      notifyListeners();
    } catch (e) {
      errorMessage = userErrorKey(e, fallbackKey: 'prof_photo_upload_failed');
      notifyListeners();
    } finally {
      _photoSyncing = false;
      notifyListeners();
    }
  }

  Future<void> deleteImage() async {
    if (imagePath != null) {
      final f = File(imagePath!);
      if (await f.exists()) await f.delete();
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('profile_image');
    imagePath = null;

    final uid = canonicalPhoneId(phone);
    if (uid.length >= 12) {
      try {
        final oldPath = _photoPath;
        await _userRepo.updatePhoto(uid: uid, photoUrl: '');
        photoUrl = '';
        _photoPath = '';
        unawaited(_savePhotoUrlPref(''));
        if (oldPath.isNotEmpty) {
          unawaited(_profilePhoto.deleteByPath(oldPath));
        }
        unawaited(TreeService.ensureMyTree().catchError((_) => <String, dynamic>{}));
      } catch (_) {}
    }
    notifyListeners();
  }

  /// Eski APK: faqat lokal saqlangan rasmni bir marta serverga yuklash.
  Future<void> _migrateLocalPhotoIfNeeded(String uid, UserModel user) async {
    if (_photoSyncing || uid.length < 12) return;
    if (user.photoUrl.isNotEmpty) return;
    final path = imagePath;
    if (path == null || path.isEmpty) return;
    final f = File(path);
    if (!await f.exists()) return;
    _photoSyncing = true;
    try {
      final uploaded = await _profilePhoto.upload(
        userId: uid,
        image: XFile(path),
      );
      await _userRepo.updatePhoto(
        uid: uid,
        photoUrl: uploaded.url,
        photoPath: uploaded.path,
      );
      photoUrl = uploaded.url;
      _photoPath = uploaded.path;
      unawaited(_savePhotoUrlPref(photoUrl));
      unawaited(TreeService.ensureMyTree().catchError((_) => <String, dynamic>{}));
      notifyListeners();
    } catch (_) {
      // Silent — keyingi ochilishda qayta uriniladi.
    } finally {
      _photoSyncing = false;
    }
  }

  Future<void> _changePhone(String newPhone) async {
    try {
      final snapshot = await _fingerprintService.collect();
      final fingerprintHash = snapshot.hash;
      if (!DeviceBindingRepository.isValidFingerprintHash(fingerprintHash)) {
        _showError('prof_device_id_invalid');
        return;
      }
      // Klient `device_bindings` ni oldindan o'qimaydi (ega 2026-12-06: rules faqat egasiga `get`,
      // hujjat ID endi xom hash emas). Binding yo'q bo'lsa server `not-found` qaytaradi →
      // [phoneChangeErrorKey] → 'prof_device_not_found'.
      await FirebaseFunctions.instance
          .httpsCallable('changeDevicePhone')
          .call({
        'deviceFingerprintHash': fingerprintHash,
        'newPhone': phoneDigits(newPhone),
      });
      await _load();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_phone', canonicalPhoneId(newPhone));
      phone = canonicalPhoneId(newPhone);
      notifyListeners();
    } on FirebaseFunctionsException catch (e) {
      debugPrint('changeDevicePhone failed: ${e.code} ${e.message}');
      _showError(phoneChangeErrorKey(e.code, e.message));
    } catch (e) {
      debugPrint('changeDevicePhone failed: $e');
      _showError('profile_phone_change_failed');
    }
  }

  /// `changeDevicePhone` CF хатоси → l10n калити (`assets/lang/*.json`).
  ///
  /// CF диагностик кодни `message`да қайтаради (`DEVICE_NOT_YOURS` ва ҳ.к.,
  /// админ аудити 2026-10-08). Фойдаланувчига хом код ёки stack trace эмас,
  /// тушунарли матн кўрсатилади (CLAUDE.md 25-банд).
  @visibleForTesting
  static String phoneChangeErrorKey(String code, String? message) {
    switch (message) {
      case 'DEVICE_NOT_YOURS':
        return 'profile_phone_change_not_yours';
      case 'PHONE_BOUND_OTHER_DEVICE':
        return 'profile_phone_change_bound_other';
      case 'PHONE_HAS_ACCOUNT':
        return 'profile_phone_change_has_account';
      case 'Phone login required':
        return 'profile_phone_change_login_required';
      // Ega 2026-12-06: klient oldindan o'qimaydi — binding yo'qligini server aytadi.
      case 'Device binding not found':
        if (code == 'not-found') return 'prof_device_not_found';
    }
    if (code == 'unauthenticated') return 'profile_phone_change_login_required';
    return 'profile_phone_change_failed';
  }

  void _showError(String message) {
    errorMessage = message;
    notifyListeners();
  }

  // ─── Snackbar xabarlarini "iste'mol" qilish ───────────────────────
  String? consumeError() {
    final m = errorMessage;
    errorMessage = null;
    return m;
  }

  String? consumeSuccess() {
    final m = successMessage;
    successMessage = null;
    return m;
  }

  // ─── Chiqib ketish ─────────────────────────────────────────────────
  Future<void> logout() async {
    IntercityDriverResume.resetSession();
    final prefs = await SharedPreferences.getInstance();
    final role = prefs.getString('role') ?? '';
    final userId = prefs.getString('userId') ?? '';
    if (role == 'courier' && userId.isNotEmpty) {
      // Жонли ҳолат фақат `provider_presence`да (D-CLEAN-1) — чиқишда
      // offline қилинади. Акс ҳолда одам тизимдан чиққандан кейин ҳам
      // 2 дақиқа (sweep қадами) «онлайн» бўлиб турарди ва унга сўров
      // келарди.
      try {
        await ProviderPresenceRepository().goOffline(userId);
      } catch (_) {}
    }
    // QR орқали кирилган компьютер: шу web сессия серверда ҳам бекор (телефонга тегмайди).
    if (kIsWeb) await QrWebAuth.selfLogout();
    await FirebaseAuth.instance.signOut();
    await prefs.remove('phone_reverified');
    // Til tanlovi saqlanadi — chiqishda til qurilma tiliga qaytmasin
    // (ega 2026-11-19).
    await LocaleUtils.clearPrefsKeepingLanguage(prefs);
  }
}
