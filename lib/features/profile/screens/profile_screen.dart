import '../../relatives/widgets/family_prompt.dart' show FamilyLinksEntryTile;
import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../../core/brand_labels.dart';
import '../../../core/app_share.dart';
import '../../../core/geo/geo_names.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/widgets/driver_status_chip.dart';
import '../../../shared/widgets/wallet_topup_ui.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/navigation/tab_visibility.dart';
import '../../../core/service_config_holder.dart';
import '../../../l10n/app_localizations.dart';
import '../../../repositories/driver_repository.dart';
import '../../../repositories/user_repository.dart';
import '../../../services/location_service.dart';
import '../../seller/screens/seller_pos_screen.dart';
import '../../onboarding/screens/onboarding_screen.dart';
import '../../ops_report/ops_cost_report_entry.dart';
import '../../qr_login/data/qr_login_api.dart';
import '../../qr_login/screens/web_sessions_screen.dart';
import '../../realty/screens/my_realty_listings_screen.dart';
import '../../tutors/open_tutors.dart';
import '../../tutors/tutor_catalog.dart';
import '../controllers/profile_controller.dart';
import '../widgets/cabinet_ui.dart';
import '../widgets/holiday_reminders_toggle.dart';
import '../widgets/ride_age_range_toggle.dart';
import '../../assistant/floating/ava_bubble_toggle.dart';
import 'address_edit_screen.dart';
import 'user_info_screen.dart';
import '../../../core/theme/app_theme.dart';
// «Талаб ва таклифлар» бўлими (эга қарори, 2026-10-03).
import '../../demand_offer/domain/canonical_id.dart';
import '../../demand_offer/presentation/activity/demand_activity_entry.dart';

/// Кабинет аватари (92 px доира) декод эни, px — 3x экран учун ҳам етарли (аудит H10).
const int kProfileAvatarDecodeWidth = 300;

/// Профил — аватар, манзил, фойдаланувчи маълумотлари, роль панеллари.
/// Сотиш, хабарлар, чат, кошелёк — бош экран пастида (HomeBottomBar).
///
/// Эски "Сафарлар тарихи" ва "Буюртмалар тарихи" — олиб ташланди.
/// Маълумот сақланиб қолади, лекин шу йерда кўрсатилмайди (профил —
/// "сервислар маркази", тарихни ўз модулдан кўрилади).
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Anonim (guest) foydalanuvchida telefon-orqali profil hali mavjud
    // emas — to'liq ProfileController oqimi o'rniga ixtiyoriy ravishda
    // telefon-registratsiyaga (mavjud OnboardingScreen, o'zgarishsiz)
    // o'tkazuvchi qisqa taklif ko'rsatiladi.
    if (FirebaseAuth.instance.currentUser?.isAnonymous ?? false) {
      return const _AnonymousProfileView();
    }
    return ChangeNotifierProvider<ProfileController>(
      create: (ctx) => ProfileController(
        driverRepo: ctx.read<DriverRepository>(),
        userRepo: ctx.read<UserRepository>(),
        locationService: ctx.read<LocationService>(),
      )..load(),
      child: const _ProfileView(),
    );
  }
}

class _AnonymousProfileView extends StatelessWidget {
  const _AnonymousProfileView();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(title: Text(context.tr('profile'))),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.person_outline_rounded,
                  size: 64, color: AppColors.primaryText),
              const SizedBox(height: 16),
              Text(
                context.tr('profile_login_cta'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(
                          builder: (_) => const OnboardingScreen()),
                      (_) => false,
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.buttonFill,
                    foregroundColor: AppColors.onPrimary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Text(
                    context.tr('ob_start'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileView extends StatefulWidget {
  const _ProfileView();

  @override
  State<_ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<_ProfileView> {
  static const _green = AppColors.primaryText;
  static const String _rolePin = '2024';

  int _roleTapCount = 0;
  DateTime? _lastRoleTap;

  /// Ҳамён қатори учун жонли баланс (бош экрандан ҳамён карточкаси олиб
  /// ташланган, эга қарори 2026-10-18: ҳамёнга кириш — Кабинетнинг биринчи қатори).
  late final Stream<int> _walletBalance = walletBalanceStream();

  /// «Компьютерда кириш» (QR, эга 2026-11-28): фақат телефонда, сервер босқичи рухсат берса
  /// ёки фаол web кириш бўлса (OFF'да ҳам чиқиш мумкин бўлсин). Жараёнда бир марта сўралади.
  bool _webSessionsVisible = false;

  /// Эга 2026-12-02: «Уланган компьютерлар рўйхати кўрсатилсин» — қатор остида уланганлар номи.
  List<QrWebSessionItem> _webItems = const [];

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) unawaited(_probeWebSessions());
  }

  /// Кабинет таби тирик сақланади (аудит H9, 2026-12-07): қайта танланганда маълумот
  /// [ProfileController.refreshAfter] дан эски бўлсагина қайта ўқилади (аввал ҳар ташрифда).
  bool _tabVisible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TabVisibility.of(context);
    if (visible == _tabVisible) return;
    _tabVisible = visible;
    if (!visible) return;
    final c = context.read<ProfileController>();
    if (c.isStale()) unawaited(c.load());
  }

  Future<void> _probeWebSessions() async {
    try {
      final l = FirebaseQrLoginApi.cachedList ?? await FirebaseQrLoginApi().listSessions();
      if (mounted && (l.enabled || l.items.isNotEmpty)) {
        setState(() {
          _webSessionsVisible = true;
          _webItems = l.items;
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final c = context.watch<ProfileController>();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final err = c.consumeError();
      // Контроллер хабарлари — l10n калитлари (`key` ёки `key|param`).
      if (err != null && mounted) {
        _snack(context.trMsg(err), isError: true);
      }
      final ok = c.consumeSuccess();
      if (ok != null && mounted) _snack(context.trMsg(ok));
    });

    final c0 = context.ava;
    final demandUid = canonicalUserId(c.phone);

    return Scaffold(
      backgroundColor: c0.bg,
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: Listenable.merge([ServiceConfigHolder.revision, GeoNames.revision]),
          builder: (context, _) {
            final district = BrandLabels.districtContextFor(context.contentLang) ?? '';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(loc.translate('home_nav_cabinet')),
                if (district.isNotEmpty)
                  Text(
                    '${BrandLabels.brand} · $district',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AppColors.onPrimary.withValues(alpha: 0.75),
                    ),
                  ),
              ],
            );
          },
        ),
        backgroundColor: AppColors.appBar,
        foregroundColor: AppColors.onPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      // Pull-to-refresh: ism/манзил/расм сервердан қайта ўқилади.
      body: RefreshIndicator(
        color: c0.brandText,
        onRefresh: c.load,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(children: [
            CabinetHeader(
              avatar: _headerAvatar(c),
              title: '${_honorific(c, loc)} ${c.name.isEmpty ? '—' : c.name}',
              phone: c.phone,
              roleLabel: _roleLabel(context, c.role, loc),
              changePhotoLabel: loc.translate('profile_photo'),
              onAvatarTap: () => _showImagePicker(c, loc),
              onRoleTap: _onRoleLabelTap,
              // Чиқиш — ўнг юқори бурчакда ихчам стрелка (эга, 2026-10-24).
              actionIcon: Icons.logout_rounded,
              actionLabel: loc.translate('logout'),
              onAction: () => _showLogoutDialog(c, loc),
              // Ҳайдовчи индикатори — ҳедер ичида (фақат ҳайдовчида кўринади).
              footer: demandUid.isEmpty
                  ? null
                  : DriverStatusChip(
                      key: ValueKey(demandUid),
                      userId: demandUid,
                      alignment: Alignment.center,
                    ),
            ),
            // Ҳамён — Кабинетнинг биринчи қатори (эга қарори, 2026-10-18).
            StreamBuilder<int>(
              stream: _walletBalance,
              builder: (context, snap) => KeyedSubtree(
                key: const ValueKey('profile-wallet-tile'),
                child: CabinetWalletCard(
                  title: context.tr('wlt_profile_title'),
                  // Баланс номаълум (юкланмаган/хато) — ёлғон «0» кўрсатилмайди.
                  balanceText: snap.hasData ? formatMoney(snap.data!) : null,
                  hint: context.tr('wlt_profile_sub'),
                  actionLabel: context.tr('cab_topup'),
                  onTap: () => openWalletTopUp(Navigator.of(context)),
                ),
              ),
            ),
            if (!c.hasUsableAddress)
              CabinetNotice(
                text: loc.translate('profile_address_incomplete_banner'),
                actionLabel: loc.translate('profile_fill_address'),
                onAction: _openAddress,
              ),
            CabinetSection(
              title: context.tr('cab_sec_account'),
              children: [
                CabinetRow(
                  icon: Icons.person_rounded,
                  title: loc.translate('profile_user_info_title'),
                  subtitle: c.addressDisplay.isEmpty
                      ? loc.translate('profile_address_not_entered')
                      : c.addressDisplay,
                  onTap: () async {
                    // Yangi route — alohida widget tree, shu sababli mavjud
                    // `ProfileController` instance'ni qo'lda forward qilamiz, aks holda
                    // UserInfoScreen `context.read<ProfileController>()` topa olmaydi.
                    final controller = context.read<ProfileController>();
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ChangeNotifierProvider<ProfileController>.value(
                          value: controller,
                          child: const UserInfoScreen(),
                        ),
                      ),
                    );
                    if (mounted) controller.load();
                  },
                ),
                if (_webSessionsVisible)
                  CabinetRow(
                    key: const ValueKey('profile-web-sessions'),
                    icon: Icons.computer_rounded,
                    title: context.tr('qrl_sessions_title'),
                    subtitle: _webItems.isEmpty
                        ? context.tr('qrl_sessions_sub')
                        : context.tr('qrl_sessions_connected').replaceAll('{list}', [
                            for (final s in _webItems) s.browserLabel.isEmpty ? context.tr('qrl_unknown_device') : s.browserLabel,
                          ].join(', ')),
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const WebSessionsScreen()),
                      );
                      // Экранда уланган/чиқарилган бўлса — рўйхат янгиланган (cachedList).
                      final l = FirebaseQrLoginApi.cachedList;
                      if (mounted && l != null) setState(() => _webItems = l.items);
                    },
                  ),
              ],
            ),
            // Курьерлик, кафе-ресторан / уй ошпази, ҳайдовчи (автомобиль, смена,
            // чиқиш) ва дўкон «＋ → Менинг бизнесим» га кўчди (эга, 2026-10-16):
            // Кабинет — бошқариш жойи, бошлаш эмас.
            CabinetSection(
              title: context.tr('cab_sec_activity'),
              children: [
                // ТАЛАБ ВА ТАКЛИФЛАР (эга қарори, 2026-10-03): пастки
                // навигацияга янги таб қўшилмайди — бўлим шу ерда туради.
                if (demandUid.isNotEmpty)
                  CabinetRow(
                    icon: Icons.swap_horiz_rounded,
                    title: loc.translate('profile_demand_offer_section'),
                    subtitle: context.tr('profile_demand_offer_hint'),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => DemandActivityEntry(userId: demandUid),
                      ),
                    ),
                  ),
                // Кўчмас мулк объектлари — фойдаланувчининг ўз контенти,
                // шунинг учун профилда туради (бўлим экранида эмас).
                CabinetRow(
                  icon: Icons.apartment_rounded,
                  title: context.tr('realty_my_title'),
                  subtitle: context.tr('realty_my_subtitle'),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const MyRealtyListingsScreen()),
                  ),
                ),
                // «Ўқув марказлари ва репетиторлар» (эга 2026-11-28): ўқитувчи маълумотларини шу ерда бошқаради.
                if (ServiceConfigHolder.isVisible(kTutorsModuleId))
                  CabinetRow(
                    icon: Icons.co_present_rounded,
                    title: context.tr('tutor_cabinet_title'),
                    subtitle: context.tr('tutor_cabinet_sub'),
                    onTap: () => openTutorCabinet(
                      context,
                      phone: c.phone,
                      onNeedPhone: () => _snack(context.tr('need_phone_profile'), isError: true),
                    ),
                  ),
                if (c.role == 'seller' || c.role == 'admin' || c.role == 'superadmin')
                  CabinetRow(
                    icon: Icons.point_of_sale_rounded,
                    title: context.tr('cab_seller_panel'),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SellerPosScreen()),
                    ),
                  ),
                // «Харажатлар ҳисоботи» (эга 2026-12-06): superadmin ёки эга рақами; рухсат — серверда.
                ...opsCostReportProfileRows(context, role: c.role, phone: c.phone),
              ],
            ),
            CabinetSection(
              title: context.tr('cab_sec_app'),
              children: [
                CabinetRow(
                  icon: Icons.ios_share_rounded,
                  title: context.tr('app_share_title'),
                  subtitle: context.tr('app_share_subtitle'),
                  onTap: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final failedText = context.tr('app_share_failed');
                    final ok = await shareAvaApp(context);
                    if (!ok && mounted) {
                      messenger.showSnackBar(SnackBar(content: Text(failedText)));
                    }
                  },
                ),
                // «Байрам эслатмалари» (эга 2026-11-26) — ўчириб қўйиш мумкин.
                const HolidayRemindersToggle(),
                // «Ёш оралиғим шаҳарлараро сафарда кўринсин» (эга 2026-12-19) — аниқ сана кўринмайди.
                const RideAgeRangeToggle(),
                // «AI ёрдамчи пуфакчаси» (эга 2026-12-13): «Ўчириш»дан кейин шу ердан қайта ёқилади.
                const AvaBubbleToggle(),
                // Оила боғланиши (эга 2026-11-28): турмуш ўртоғи ва қариндошлар — ўзаро тасдиқ.
                const FamilyLinksEntryTile(),
                // «Чиқиш» қатори бу ерда йўқ: у ҳедернинг ўнг юқори бурчагидаги
                // ихчам стрелкага кўчди (эга, 2026-10-24).
              ],
            ),
            const SizedBox(height: 32),
          ]),
        ),
      ),
    );
  }

  // ────────────────────────────────────────────────────────────────────
  // HEADER YORDAMCHILARI
  // ────────────────────────────────────────────────────────────────────
  Widget _headerAvatar(ProfileController c) {
    final initial = Center(
      child: Text(
        c.name.isNotEmpty ? c.name[0].toUpperCase() : '?',
        style: const TextStyle(
            fontSize: 38, fontWeight: FontWeight.bold, color: _green),
      ),
    );
    if (c.imagePath != null) {
      final f = File(c.imagePath!);
      if (f.existsSync()) {
        return Image.file(f, fit: BoxFit.cover);
      }
    }
    if (c.photoUrl.isNotEmpty) {
      // Аудит H10 (2026-12-07): юкланаётганда бўш доира эмас — бош ҳарф; диск кеши (кейинги очилишда дарҳол);
      // 92 px доира учун кичрайтириб декодланади. Юкланмаса — синиқ белги эмас, бош ҳарф.
      return CachedNetworkImage(
        imageUrl: c.photoUrl,
        fit: BoxFit.cover,
        memCacheWidth: kProfileAvatarDecodeWidth,
        fadeInDuration: Duration.zero,
        placeholder: (_, __) => initial,
        errorWidget: (_, __, ___) => initial,
      );
    }
    return initial;
  }

  Future<void> _openAddress() =>
      AddressGate.edit(context, context.read<ProfileController>());

  // ────────────────────────────────────────────────────────────────────
  // DIALOGS
  // ────────────────────────────────────────────────────────────────────
  void _showImagePicker(ProfileController c, AppLocalizations loc) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 16),
          Text(loc.translate('photo_source'),
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          ListTile(
            leading: const Icon(Icons.photo_library, color: _green),
            title: Text(loc.translate('gallery')),
            onTap: () {
              Navigator.pop(context);
              c.pickImage(ImageSource.gallery);
            },
          ),
          ListTile(
            leading: const Icon(Icons.camera_alt, color: _green),
            title: Text(loc.translate('camera')),
            onTap: () {
              Navigator.pop(context);
              c.pickImage(ImageSource.camera);
            },
          ),
          if (c.imagePath != null)
            ListTile(
              leading: const Icon(Icons.delete, color: Colors.red),
              title: Text(loc.translate('delete_photo'),
                  style: const TextStyle(color: Colors.red)),
              onTap: () {
                Navigator.pop(context);
                c.deleteImage();
              },
            ),
        ]),
      ),
    );
  }

  void _showLogoutDialog(ProfileController c, AppLocalizations loc) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(loc.translate('logout_confirm')),
        content: Text(loc.translate('logout_message')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(loc.translate('cancel')),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(context);
              await c.logout();
              if (!mounted) return;
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const OnboardingScreen()),
                (_) => false,
              );
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: Text(loc.translate('logout'),
                style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _onRoleLabelTap() {
    final now = DateTime.now();
    if (_lastRoleTap != null &&
        now.difference(_lastRoleTap!) > const Duration(seconds: 2)) {
      _roleTapCount = 0;
    }
    _roleTapCount++;
    _lastRoleTap = now;
    if (_roleTapCount >= 7) {
      _roleTapCount = 0;
      _showRolePinDialog();
    }
  }

  Future<void> _showRolePinDialog() async {
    final loc = AppLocalizations.of(context)!;
    final pinController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('PIN'),
        content: TextField(
          controller: pinController,
          keyboardType: TextInputType.number,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'PIN'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(loc.translate('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('OK'),
          ),
        ],
      ),
    );

    final entered = pinController.text;
    pinController.dispose();

    if (!mounted || confirmed != true) return;

    if (entered != _rolePin) {
      _snack(context.tr('prof_pin_wrong'), isError: true);
      return;
    }

    final c = context.read<ProfileController>();
    if (c.role == 'driver') {
      _snack(context.tr('prof_driver_pin_blocked'), isError: true);
      return;
    }
    final newRole = c.role == 'courier' ? 'user' : 'courier';
    final ok = await c.quickSaveRole(newRole);
    if (!mounted) return;
    if (!ok && c.errorMessage != null) {
      _snack(context.trMsg(c.errorMessage!), isError: true);
      c.consumeError();
      return;
    }
    await c.load();
    if (!mounted) return;
    _snack(context.trMsg('prof_role_changed',
        params: {'role': _roleLabel(context, c.role, loc)}));
  }

  void _snack(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: isError ? Colors.red : AvaLight.ok,
      behavior: SnackBarBehavior.floating,
    ));
  }

  String _honorific(ProfileController c, AppLocalizations loc) =>
      c.gender == 'female'
          ? loc.translate('madam')
          : loc.translate('mister');

  String _roleLabel(BuildContext context, String role, AppLocalizations loc) {
    switch (role) {
      case 'driver':
        return loc.translate('driver_role');
      case 'courier':
        return context.tr('courier_role');
      case 'admin':
        return context.tr('admin_role');
      default:
        return loc.translate('user_role');
    }
  }
}
