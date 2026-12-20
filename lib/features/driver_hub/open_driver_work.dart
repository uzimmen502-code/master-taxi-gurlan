// «Ҳайдовчи бўлиш» / «Ҳайдовчи панели» — БИТТА йўл (эга 2026-12-20, батч 153 5-банд).
//
// Аввал бу мантиқ бош экраннинг `_openWork` / `_runWorkChoice` / `_submitTaxiVerification` ичида эди ва
// фақат «＋» менюсидан очиларди. Энди «＋» менюси ҳам, Шаҳарлараро / Маҳаллий такси / Маршрут йўловчи
// экранлари тепасидаги қизил «+» ([DriverPlusButton]) ҳам шу функцияни чақиради — мантиқ такрорланмайди.
// Ҳолатлар сервер томонда ўзгаради (рўйхатдан ўтиш, текширув — мавжуд оқимлар); бу файл фақат экранларни очади.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/driver_roles.dart';
import '../../repositories/driver_repository.dart';
import '../../repositories/user_repository.dart';
import '../../shared/car/car_edit_dialog.dart';
import '../../shared/widgets/market_add_button.dart';
import '../../shared/widgets/taxi_agreement_sheet.dart';
import '../home/home_module_gate.dart';
import '../home/home_screen.dart' show needPhoneForAction, openWalletScreenFor;
import '../home/widgets/work_roles_sheet.dart';
import '../intercity_taxi/driver/intercity_driver_onboarding.dart';
import '../local_taxi/passenger/screens/local_taxi_screen.dart';
import '../marshrut/passenger/screens/marshrut_taxi_screen.dart';
import 'driver_hub_actions.dart';
import 'screens/driver_hub_screen.dart';

/// Иш панели ([DriverHubScreen]) турлари — модул дарвозаси «＋» менюсидагидек ([HomeModuleGate.canOpen]).
List<WorkChoice> driverWorkChoices(bool Function(String moduleId) canOpen) => [
      if (canOpen('intercity')) WorkChoice.intercity,
      if (canOpen('local_taxi')) WorkChoice.local,
      if (canOpen('marshrut')) WorkChoice.marshrut,
    ];

/// Иш панелини очади. [phone] — фойдаланувчи телефони (меҳмон текшируви чақирувчида: «＋» менюси
/// `avaCreateRoute`, қизил «+» — [DriverPlusButton]). [push] — экран очувчи (бош экран ўз `_push`ини беради);
/// [openCourierWork] — курьер тури (панелга келмайди, enum тўлиқлиги учун); [onRolesChanged] — панел ёпилгач
/// ва тур амалидан кейин (бош экран ҳайдовчи ҳолатини янгилайди).
Future<void> openDriverWork(
  BuildContext context, {
  required String phone,
  Future<void> Function(Widget screen)? push,
  Future<void> Function()? openCourierWork,
  VoidCallback? onRolesChanged,
}) async {
  final nav = Navigator.of(context);
  final open = push ?? (Widget s) => nav.push(MaterialPageRoute<void>(builder: (_) => s));
  final uid = phoneDigits(phone);
  final driverRepo = context.read<DriverRepository>();

  Future<HubSubmitResult> submitVerification() async {
    // «Текширувга юбориш»: сервер ҳал қилади (`requestCapability`) — келишув керак бўлса варақ тақдим қилинади,
    // қабул қилингач админ текшируви кутилади. Янги ҳолат (`verified` ва ҳ.к.) фақат админ/тизим томонидан.
    try {
      final res = await driverRepo.requestTaxiCapability();
      if ((res['accountId'] ?? '').toString().isEmpty) return HubSubmitResult.failed;
      if (res['agreementRequired'] != true) return HubSubmitResult.alreadySent;
      if (!context.mounted) return HubSubmitResult.cancelled;
      final ok = await showTaxiAgreementSheet(
        context,
        version: (res['agreementVersion'] as int?) ?? 1,
        primaryColor: AppColors.primary,
      );
      return ok ? HubSubmitResult.sent : HubSubmitResult.cancelled;
    } catch (_) {
      return HubSubmitResult.failed;
    }
  }

  await open(DriverHubScreen(
    choices: driverWorkChoices(HomeModuleGate.canOpen),
    loadRoles: () => driverRepo.driverRoles(uid),
    loadCar: () => UserRepository().getCarInfo(canonicalPhoneId(uid)),
    onAction: (picked, roles) => runDriverWorkChoice(
      context,
      picked,
      roles,
      push: open,
      openCourierWork: openCourierWork,
      onRolesChanged: onRolesChanged,
    ),
    onEditCar: () async {
      await showCarEditDialog(context, uid: uid);
    },
    onDeleteCar: () => confirmAndDeleteCar(context, uid: canonicalPhoneId(uid)),
    onEndShift: () => endDriverShiftWithConfirm(
      context,
      uid: canonicalPhoneId(uid),
      driverRepo: driverRepo,
    ),
    onLeaveType: (choice) async {
      await leaveDriverTypeWithConfirm(
        context,
        uid: canonicalPhoneId(uid),
        taxiType: choice.name,
      );
    },
    onSubmitVerification: submitVerification,
    onOpenWallet: () => openWalletScreenFor(context, uid),
  ));
  if (context.mounted) onRolesChanged?.call();
}

/// Иш панелидаги (ва «Бугун AVA'да» иш таклифидаги) тур амали: ҳали ҳайдовчи бўлмаган тур — аввал тасдиқ (бекор
/// қилиш ҳеч нарса ёзмайди), кейин мавжуд оқим. Параметрлар — [openDriverWork]дагидек.
Future<void> runDriverWorkChoice(
  BuildContext context,
  WorkChoice picked,
  DriverRoles roles, {
  Future<void> Function(Widget screen)? push,
  Future<void> Function()? openCourierWork,
  VoidCallback? onRolesChanged,
}) async {
  final nav = Navigator.of(context);
  final open = push ?? (Widget s) => nav.push(MaterialPageRoute<void>(builder: (_) => s));
  if (picked != WorkChoice.courier && !roles.types.contains(picked.name)) {
    if (!await confirmBecomeDriver(context, picked) || !context.mounted) return;
  }
  switch (picked) {
    case WorkChoice.intercity:
      await IntercityDriverOnboarding.run(context);
    case WorkChoice.local:
      await open(const LocalTaxiScreen(startDriverOnOpen: true));
    case WorkChoice.marshrut:
      await open(const MarshrutTaxiScreen(startDriverOnOpen: true));
    case WorkChoice.courier:
      await openCourierWork?.call();
  }
  if (context.mounted) onRolesChanged?.call();
}

/// Шаҳарлараро / Маҳаллий такси / Маршрут йўловчи экранлари тепасидаги анъанавий қизил «+» = «Ҳайдовчи бўлиш»
/// («＋» менюсидаги айнан ўша оқим — [openDriverWork]). Меҳмон (телефон йўқ) — `needPhoneForAction`.
class DriverPlusButton extends StatefulWidget {
  const DriverPlusButton({super.key, this.loadPhone, this.onGuest, this.onOpen});

  /// Тест учун: телефон манбаи (сукут — SharedPreferences `user_phone`, бош экран билан бир хил).
  final Future<String> Function()? loadPhone;

  /// Тест учун: меҳмон амали (сукут — [needPhoneForAction]).
  final void Function(BuildContext context)? onGuest;

  /// Тест учун: панел очиш (сукут — [openDriverWork]).
  final Future<void> Function(BuildContext context, String phone)? onOpen;

  static Future<String> _prefsPhone() async {
    try {
      return phoneDigits((await SharedPreferences.getInstance()).getString('user_phone') ?? '');
    } catch (_) {
      return '';
    }
  }

  @override
  State<DriverPlusButton> createState() => _DriverPlusButtonState();
}

class _DriverPlusButtonState extends State<DriverPlusButton> {
  bool _busy = false;

  Future<void> _tap() async {
    if (_busy) return; // қўш босишдан ҳимоя
    _busy = true;
    try {
      final phone = await (widget.loadPhone ?? DriverPlusButton._prefsPhone)();
      if (!mounted) return;
      // Меҳмон шарти «＋» менюси билан бир хил (`phoneDigits(phone).length < 9`).
      if (phoneDigits(phone).length < 9) {
        (widget.onGuest ?? needPhoneForAction)(context);
        return;
      }
      await (widget.onOpen ?? (BuildContext ctx, String p) => openDriverWork(ctx, phone: p))(context, phone);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => MarketAddButton(
        key: const ValueKey('driver-plus'),
        tooltip: context.tr('home_create_driver'),
        onTap: _tap,
      );
}
