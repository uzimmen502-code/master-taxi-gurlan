import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/service_config_holder.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../models/job_ad.dart';
import '../../../repositories/jobs_repository.dart';
import '../../business_map/data/business_repository.dart';
import '../../supermarket/partner/sm_partner_registration.dart' show SmPartnerOfferTile;
import '../../business_map/domain/business.dart';
import '../../business_map/screens/business_products_screen.dart';
import '../../jobs/jobs_sections.dart';
import '../../vacancies/domain/job_vacancy.dart';
import '../../vacancies/screens/vacancies_screen.dart' show confirmDeleteOwnVacancy;
import '../../vacancies/screens/vacancy_form_screen.dart';
import '../../wholesale/models/wholesale_seller.dart';
import '../../wholesale/open_wholesale_seller.dart';
import '../../wholesale/repositories/wholesale_sellers_repository.dart';
import '../data/factories_repository.dart';
import '../domain/factory_profile.dart';

/// Заводни бошқариш (эга 2026-11-28; 2026-11-29 тузатишлар): тизим уланишларни ТАКЛИФ ҚИЛАДИ, завод ЎЗИ ёқади —
/// Улгуржида сотиш, AVAGram видеолари, вакансиялар, «AVA'га таъминотчи бўлишга тайёрман»; «Тасдиқланган ишлаб
/// чиқарувчи» сўрови. Сақлаш — `setMyFactoryOptions` (сервер эгаликни ва `manufacturing` турини текширади).
///
/// 2026-11-29: «Маҳсулотлар» қатори (каталог/қўшиш шу ердан ҳам); «Улгуржида сотиш» — Улгуржи сотувчи профилига
/// ҳақиқий йўл (ҳолатга қараб: рўйхатдан ўтиш / текширувда / дўконим); рад этиш ва бекор қилиш сабаби кўринади.
/// Натижа (pop) — янгиланган [Business] ёки `null` (ўзгармади).
class FactoryManageScreen extends StatefulWidget {
  const FactoryManageScreen({
    super.key,
    required this.business,
    this.save,
    this.loadSeller,
    this.openProducts,
    this.watchVacancies,
    this.deleteBusiness,
    this.onDeleted,
  });

  final Business business;

  /// Завод ўчирилгач (эга 2026-12-03) — чақирувчи экран ҳам ёпилсин (масалан завод саҳифаси).
  final VoidCallback? onDeleted;

  /// Тест учун: заводнинг ўз вакансиялари оқими (сукут — эганинг `ads`идан `business:{id}` иш берувчилилари).
  @visibleForTesting
  final Stream<List<JobAd>> Function(Business b)? watchVacancies;

  /// Тест учун: заводни ўчириш (сукут — `deleteMyBusiness`).
  @visibleForTesting
  final Future<void> Function(Business b)? deleteBusiness;

  /// Тест учун: сервер чақируви ўрнига → ҳолат (`producerStatus`).
  @visibleForTesting
  final Future<String> Function(FactoryOptions options, bool requestVerification)? save;

  /// Тест учун: эганинг Улгуржи сотувчи ҳужжати.
  @visibleForTesting
  final Future<WholesaleSeller?> Function(String phone)? loadSeller;

  /// Тест учун: «Маҳсулотлар» ([BusinessProductsScreen] ўрнига).
  @visibleForTesting
  final Future<void> Function(BuildContext context, Business b)? openProducts;

  @override
  State<FactoryManageScreen> createState() => _FactoryManageScreenState();
}

class _FactoryManageScreenState extends State<FactoryManageScreen> {
  late FactoryOptions _o = widget.business.factoryOptions;
  late String _status = widget.business.producerStatus;
  bool _busy = false;

  /// Улгуржи сотувчи ҳолати: `null` — юкланмоқда/ўқилмади.
  late final Future<WholesaleSeller?> _seller = _loadSeller();

  Future<WholesaleSeller?> _loadSeller() async {
    try {
      return await (widget.loadSeller ?? WholesaleSellersRepository().fetchByPhone)(widget.business.ownerId);
    } catch (e) {
      debugPrint('[FactoryManage] FACTORY_SELLER_FAILED: $e');
      return null;
    }
  }

  Future<void> _save({bool requestVerification = false}) async {
    setState(() => _busy = true);
    try {
      final st = await (widget.save?.call(_o, requestVerification) ??
          FactoriesRepository().setOptions(widget.business.id, _o, requestVerification: requestVerification));
      if (!mounted) return;
      setState(() => _status = st.isEmpty ? _status : st);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('factory_saved'))));
      Navigator.of(context).pop(_updated());
    } catch (e) {
      debugPrint('[FactoryManage] save: $e');
      final code = e is FirebaseFunctionsException && e.details is Map ? (e.details as Map)['code']?.toString() : null;
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(context.tr(code == 'BUSINESS_BLOCKED' ? 'bizmap_delete_blocked' : 'factory_err_generic')),
      ));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Business _updated() => widget.business.withFactory(options: _o, producer: _status);

  /// Заводнинг ўз вакансиялари (ҳар қандай ҳолатда — эга кутилаётган/яширинни ҳам кўради). Firebase йўқ (тест)
  /// ёки хато — бўш рўйхат (экран бузилмайди).
  late final Stream<List<JobAd>> _vacancies = _openVacancies();

  Stream<List<JobAd>> _openVacancies() {
    final b = widget.business;
    try {
      if (widget.watchVacancies != null) return widget.watchVacancies!(b);
      final key = JobVacancy.employerKeyOf('business', b.id);
      return JobsRepository()
          .watchAdsByAuthor(b.ownerId)
          .map((list) => list.where((a) => a.isVacancy && a.vacancy!.employerKey == key).toList(growable: false))
          .handleError((Object e) => debugPrint('[FactoryManage] FACTORY_VACANCIES_FAILED: $e'));
    } catch (e) {
      debugPrint('[FactoryManage] FACTORY_VACANCIES_FAILED: $e');
      return Stream.value(const <JobAd>[]);
    }
  }

  Widget _vacancyList() => StreamBuilder<List<JobAd>>(
        stream: _vacancies,
        builder: (ctx, snap) {
          final list = snap.data ?? const <JobAd>[];
          if (list.isEmpty) return const SizedBox.shrink();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 8),
            Text(ctx.tr('factory_my_vacancies'), style: const TextStyle(fontWeight: FontWeight.w600)),
            for (final ad in list)
              ListTile(
                key: ValueKey('factory_vac_${ad.id}'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(ad.vacancy!.position),
                subtitle: Text(ctx.tr(JobsSections.statusKeyFor(ad.status, expired: ad.isExpired))),
                trailing: IconButton(
                  key: ValueKey('factory_vac_delete_${ad.id}'),
                  tooltip: ctx.tr('delete'),
                  icon: Icon(Icons.delete_outline_rounded, color: ctx.ava.danger),
                  onPressed: _busy ? null : () => confirmDeleteOwnVacancy(ctx, ad, phone: widget.business.ownerId),
                ),
              ),
          ]);
        },
      );

  /// Заводни ўчириш (эга 2026-12-03): «Менинг бизнесим»даги билан бир хил `deleteMyBusiness` — сервер эгаликни
  /// текширади; маҳсулотлари юмшоқ ўчади, вакансиялари ёпилади (`businessProductsCascade`).
  Future<void> _deleteFactory() async {
    final b = widget.business;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('bizmap_delete_title')),
        content: Text('${b.name}\n\n${ctx.tr('factory_delete_note')}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          TextButton(
            key: const ValueKey('factory_delete_confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('bizmap_delete'), style: TextStyle(color: ctx.ava.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await (widget.deleteBusiness ?? (x) => BusinessRepository().deleteMine(x.id))(b);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr('bizmap_deleted'))));
      Navigator.of(context).pop();
      widget.onDeleted?.call();
    } catch (e) {
      final key = BusinessRepository.deleteErrorKey(e);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.tr(key))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openProducts() async {
    final b = widget.business;
    final custom = widget.openProducts;
    if (custom != null) return custom(context, b);
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => BusinessProductsScreen(business: b)));
  }

  /// Улгуржи сотувчи бўлими (рўйхатдан ўтиш, ҳолат, ўз маҳсулотлари, буюртмалар — мавжуд [WholesaleSellerScreen]).
  void _openSellerArea() => Navigator.of(context)
      .push<void>(MaterialPageRoute(builder: (_) => WholesaleSellerScreen(phone: widget.business.ownerId)));

  Widget _wholesaleAction() => FutureBuilder<WholesaleSeller?>(
        future: _seller,
        builder: (ctx, snap) {
          if (snap.connectionState != ConnectionState.done) return const LinearProgressIndicator();
          final s = snap.data;
          final (String statusKey, String ctaKey) = s == null
              ? ('factory_ws_status_none', 'factory_wholesale_register')
              : s.isApproved
                  ? ('factory_ws_status_approved', 'factory_wholesale_profile')
                  : s.isPending
                      ? ('factory_ws_status_pending', 'factory_wholesale_profile')
                      : ('factory_ws_status_rejected', 'factory_wholesale_profile');
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ctx.tr(statusKey), key: const ValueKey('factory_ws_status'), style: TextStyle(color: ctx.ava.ink2)),
            TextButton.icon(
              key: const ValueKey('factory_open_wholesale_seller'),
              onPressed: _openSellerArea,
              icon: const Icon(Icons.storefront_rounded),
              label: Text(ctx.tr(ctaKey)),
            ),
          ]);
        },
      );

  Widget _option({
    required String key,
    required bool value,
    required ValueChanged<bool> onChanged,
    required String titleKey,
    required String hintKey,
    Widget? action,
  }) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SwitchListTile(
          key: ValueKey('factory_opt_$key'),
          contentPadding: EdgeInsets.zero,
          value: value,
          onChanged: _busy ? null : onChanged,
          title: Text(context.tr(titleKey), style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(context.tr(hintKey)),
        ),
        if (value && action != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: action),
        const Divider(height: 1),
      ]);

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final b = widget.business;
    final note = _status == widget.business.producerStatus ? b.producerNote : '';
    final revoked = _status == widget.business.producerStatus && b.producerRevoked;
    final statusKey = revoked && _status == ProducerStatus.rejected
        ? 'factory_verify_status_revoked'
        : 'factory_verify_status_${_status.isEmpty ? 'none' : _status}';
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(context.tr('factory_manage_title'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text(b.name, style: AvaText.homeCardTitle.copyWith(color: c.ink)),
          const SizedBox(height: 4),
          Text(context.tr('factory_manage_hint'), style: TextStyle(color: c.ink2)),
          const SizedBox(height: 8),
          // Маҳсулотлар — каталог шу ердан ҳам (эга 2026-11-29: «маҳсулот қўшиб бўлмаяпти»).
          ListTile(
            key: const ValueKey('factory_manage_products'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.inventory_2_outlined, color: c.ink),
            title: Text(context.tr('factory_manage_products'), style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(context.tr('factory_manage_products_hint')),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: b.isBlocked ? null : _openProducts,
          ),
          const Divider(height: 1),
          _option(
            key: 'wholesale',
            value: _o.sellWholesale,
            onChanged: (v) => setState(() => _o = _o.copyWith(sellWholesale: v)),
            titleKey: 'factory_opt_wholesale',
            hintKey: 'factory_opt_wholesale_hint',
            action: _wholesaleAction(),
          ),
          _option(
            key: 'videos',
            value: _o.showVideos,
            onChanged: (v) => setState(() => _o = _o.copyWith(showVideos: v)),
            titleKey: 'factory_opt_videos',
            hintKey: 'factory_opt_videos_hint',
          ),
          _option(
            key: 'vacancies',
            value: _o.publishVacancies,
            onChanged: (v) => setState(() => _o = _o.copyWith(publishVacancies: v)),
            titleKey: 'factory_opt_vacancies',
            hintKey: 'factory_opt_vacancies_hint',
            action: TextButton.icon(
              key: const ValueKey('factory_add_vacancy'),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => VacancyFormScreen(employerBusinessId: b.id)),
              ),
              icon: const Icon(Icons.work_outline_rounded),
              label: Text(context.tr('vac_add')),
            ),
          ),
          // Заводнинг ўз вакансиялари — шу ердан ўчириш (эга 2026-12-03); тугма ўчиқ бўлса ҳам кўринади.
          _vacancyList(),
          // Эга 2026-12-03: «AVA'га таъминотчи бўлишга тайёрман» белгиси ўрнига — ҳамма жойдаги ЯГОНА ҳамкорлик таклифи
          // (завод маълумоти рўйхатдан ўтиш формасига олдиндан тўлдирилади). Эски белги серверда тегилмайди.
          if (ServiceConfigHolder.isVisible('supermarket') && !b.isBlocked) ...[
            const SizedBox(height: 12),
            SmPartnerOfferTile(businessId: b.id, showForPartners: true),
          ],
          const SizedBox(height: 16),
          Text(context.tr('factory_verified'), style: AvaText.homeCardTitle.copyWith(color: c.ink)),
          const SizedBox(height: 4),
          Text(context.tr(statusKey), key: const ValueKey('factory_verify_status')),
          if (note.isNotEmpty && _status == ProducerStatus.rejected) ...[
            const SizedBox(height: 4),
            Text(
              context.tr('factory_verify_reason').replaceAll('{reason}', note),
              key: const ValueKey('factory_verify_reason'),
              style: TextStyle(color: c.danger),
            ),
          ],
          if (_status == ProducerStatus.approved) ...[
            const SizedBox(height: 4),
            Text(context.tr('factory_verify_rereview_hint'), style: TextStyle(color: c.ink3, fontSize: 12)),
          ],
          if (_status == ProducerStatus.none || _status == ProducerStatus.rejected) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('factory_request_verify'),
              onPressed: _busy ? null : () => _save(requestVerification: true),
              icon: const Icon(Icons.verified_outlined),
              label: Text(context.tr('factory_request_verify')),
            ),
          ],
          const SizedBox(height: 24),
          FilledButton(
            key: const ValueKey('factory_save'),
            onPressed: _busy ? null : () => _save(),
            child: Text(context.tr('factory_save')),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            key: const ValueKey('factory_delete'),
            onPressed: _busy ? null : _deleteFactory,
            icon: Icon(Icons.delete_outline_rounded, color: c.danger),
            label: Text(context.tr('factory_delete'), style: TextStyle(color: c.danger)),
          ),
        ],
      ),
    );
  }
}
