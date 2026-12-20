import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/geo/geo_context.dart';
import '../../../core/geo/geo_names.dart';
import '../../../core/geo/geo_tier_bar.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/job_ad.dart';
import '../../../repositories/jobs_repository.dart';
import '../../../shared/widgets/market_add_button.dart';
import '../../assistant/floating/ava_bubble_controller.dart' show AvaBubbleModules, AvaBubbleScope;
import '../../assistant/guide/ava_guide.dart';
import '../domain/job_vacancy.dart';
import 'vacancy_detail_screen.dart';
import 'vacancy_form_screen.dart';

/// «Иш ўринлари — Вакансиялар» (эга 2026-11-28): ФАҚАТ иш берувчи вакансиялари (`ads` type `work` + `vacancy`).
///
/// Иш қидирувчи эълонлари бу рўйхатга тушмайди: улар `ad`/`service` турида (алоҳида белгисиз) — бу экран фақат
/// сервер `vacancy` харитасини ёзган `work` ҳужжатларини кўрсатади. Ҳудуд — `jobs` модули ҳалқалари (туман →
/// вилоят → Республика), модерация ва 30 кунлик муддат — сервер.
class VacanciesScreen extends StatefulWidget {
  const VacanciesScreen({super.key, this.highlightAdId = '', this.watch, this.myPhone, this.deleteAd});

  /// Бош саҳифа тасмасидан босилган вакансия — рўйхат бошида.
  final String highlightAdId;

  /// Тест учун оқим (сукут — Firestore).
  @visibleForTesting
  final Stream<List<JobAd>> Function(GeoScope scope)? watch;

  /// Тест учун: жорий телефон (сукут — SharedPreferences `user_phone`).
  @visibleForTesting
  final String? myPhone;

  /// Тест учун: ўчириш (сукут — [JobsRepository.deleteAdByOwner]).
  @visibleForTesting
  final Future<void> Function(JobAd ad)? deleteAd;

  static const moduleId = 'jobs';

  @override
  State<VacanciesScreen> createState() => _VacanciesScreenState();
}

class _VacanciesScreenState extends State<VacanciesScreen> {
  GeoScope _scope = GeoContext.scopeFor(VacanciesScreen.moduleId);
  late Stream<List<JobAd>> _stream = _open();

  /// Жорий фойдаланувчи телефони (ўз вакансиясида «Ўчириш» тугмаси; ҳақиқий рухсат — rules `adJobsBoardDeleteOk`).
  String _myPhone = '';

  @override
  void initState() {
    super.initState();
    if (widget.myPhone != null) {
      _myPhone = widget.myPhone!;
    } else {
      currentVacancyOwnerPhone().then((p) {
        if (mounted && p.isNotEmpty) setState(() => _myPhone = p);
      });
    }
    // Бўлим йўриқномаси (эга 2026-12-20, G2): ① ҳудуд ② вакансия карточкаси ③ «Вакансия қўшиш».
    avaGuideEnter(context, AvaGuideSections.vacancies, actions: {AvaGuideActions.add: () => _add()});
  }

  void _openDetail(JobAd ad) {
    final route = MaterialPageRoute<void>(builder: (_) => VacancyDetailScreen(ad: ad));
    Navigator.of(context).push<void>(route);
    avaGuideTip(context, AvaGuideSections.vacancies, AvaGuideTriggers.vcDetail, route: route);
  }

  Stream<List<JobAd>> _open() => widget.watch?.call(_scope) ?? JobsRepository().watchVacancies(_scope);

  void _setScope(GeoScope s) {
    if (s == _scope) return;
    setState(() {
      _scope = s;
      _stream = _open();
    });
  }

  Future<void> _add() async {
    final route = MaterialPageRoute<void>(builder: (_) => const VacancyFormScreen());
    avaGuideTip(context, AvaGuideSections.vacancies, AvaGuideTriggers.vcForm, route: route);
    await Navigator.of(context).push<void>(route);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    return AvaBubbleScope(module: AvaBubbleModules.vacancies, child: Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        // Тўлиқ ном (эга 2026-11-28: «Вакансиялар: Бўш иш ўринлари») тор экранда кесилмасин — шрифт кичраяди.
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(context.tr('vac_title'), key: const ValueKey('vac_appbar_title')),
        ),
        actions: [
          // Анъанавий қизил «+» — бозорлардаги [MarketAddButton] (эга 2026-12-20, батч 153 4-банд); амали ўша.
          AvaGuideSpot(
            id: AvaGuideSpots.vcAdd,
            radius: 12,
            child: MarketAddButton(
              key: const ValueKey('vac_add'),
              tooltip: context.tr('vac_add'),
              onTap: _add,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          AvaGuideSpot(
            id: AvaGuideSpots.vcGeo,
            radius: 12,
            child: GeoTierBar(moduleId: VacanciesScreen.moduleId, scope: _scope, onChanged: _setScope),
          ),
          Expanded(
            child: StreamBuilder<List<JobAd>>(
              stream: _stream,
              builder: (ctx, snap) {
                if (snap.hasError) {
                  debugPrint('[Vacancies] VACANCIES_LOAD_FAILED: ${snap.error}');
                  return Center(child: Text(ctx.tr('vac_load_error'), key: const ValueKey('vac_error')));
                }
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final list = vacanciesWithHighlightFirst(snap.data!, widget.highlightAdId);
                if (list.isEmpty) {
                  avaGuideTip(ctx, AvaGuideSections.vacancies, AvaGuideTriggers.vcEmpty);
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(ctx.tr('vac_empty'), key: const ValueKey('vac_empty'), textAlign: TextAlign.center),
                        const SizedBox(height: 8),
                        GeoWiderHint(moduleId: VacanciesScreen.moduleId, scope: _scope, onChanged: _setScope),
                      ]),
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final card = VacancyCard(
                      ad: list[i],
                      highlighted: list[i].id == widget.highlightAdId,
                      onTap: () => _openDetail(list[i]),
                      // Ўз вакансиясини шу ерда ўчириш (эга 2026-12-03).
                      onDelete: isOwnVacancy(list[i], _myPhone)
                          ? () => confirmDeleteOwnVacancy(context, list[i], phone: _myPhone, delete: widget.deleteAd)
                          : null,
                    );
                    // Йўриқнома ② — биринчи карточка.
                    return i == 0 ? AvaGuideSpot(id: AvaGuideSpots.vcCard, radius: 12, child: card) : card;
                  },
                );
              },
            ),
          ),
        ],
      ),
    ));
  }
}

/// Босилган вакансия биринчи (қолган тартиб ўзгармайди).
List<JobAd> vacanciesWithHighlightFirst(List<JobAd> list, String id) {
  if (id.isEmpty) return list;
  final hit = list.where((a) => a.id == id).toList();
  if (hit.isEmpty) return list;
  return [...hit, ...list.where((a) => a.id != id)];
}

/// Жорий фойдаланувчининг каноник телефони (SharedPreferences `user_phone`; йўқ бўлса — '').
Future<String> currentVacancyOwnerPhone() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return canonicalPhoneId(prefs.getString('user_phone') ?? '');
  } catch (e) {
    debugPrint('[Vacancies] VACANCY_PHONE_READ_FAILED: $e');
    return '';
  }
}

/// Вакансия шу фойдаланувчиникими (`authorPhone`; 9/12 рақам шакллари тенг). Фақат UI белгиси — рухсатни rules
/// текширади.
bool isOwnVacancy(JobAd ad, String phone) => phone.isNotEmpty && phonesMatch(ad.authorPhone, phone);

/// Ўз вакансиясини ўчириш (эга 2026-12-03): тасдиқ → `ads/{id}` delete (rules: муаллиф). «Вакансиялар» рўйхати ва
/// завод бошқаруви экрани учун ЯГОНА йўл. Натижа — ўчирилдими.
Future<bool> confirmDeleteOwnVacancy(
  BuildContext context,
  JobAd ad, {
  required String phone,
  Future<void> Function(JobAd ad)? delete,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr('jobs_delete_title')),
      content: Text('${ad.vacancy?.position ?? ad.title}\n\n${ctx.tr('jobs_delete_confirm')}'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('no'))),
        TextButton(
          key: const ValueKey('vac_delete_confirm'),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(ctx.tr('delete'), style: const TextStyle(color: Colors.red)),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final doneText = context.tr('jobs_deleted');
  final errText = context.tr('jobs_err_generic');
  try {
    await (delete ?? (a) => JobsRepository().deleteAdByOwner(adId: a.id, callerPhone: phone))(ad);
    messenger?.showSnackBar(SnackBar(content: Text(doneText)));
    return true;
  } catch (e) {
    debugPrint('[Vacancies] VACANCY_DELETE_FAILED: $e');
    messenger?.showSnackBar(SnackBar(content: Text(errText), backgroundColor: Colors.red));
    return false;
  }
}

/// Вакансия карточкаси: лавозим, иш берувчи, маош, иш тартиби, ҳудуд.
class VacancyCard extends StatelessWidget {
  const VacancyCard({super.key, required this.ad, required this.onTap, this.highlighted = false, this.onDelete});

  final JobAd ad;
  final VoidCallback onTap;
  final bool highlighted;

  /// Эганинг ўз вакансияси — «Ўчириш» тугмаси; `null` — тугма йўқ.
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final v = ad.vacancy!;
    final district = GeoNames.district(ad.districtId, context.contentLang, fallback: ad.address);
    return Material(
      key: ValueKey('vac_card_${ad.id}'),
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AvaRadius.card),
        side: BorderSide(color: highlighted ? c.brand : c.line, width: highlighted ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(child: Text(v.position, style: AvaText.homeCardTitle.copyWith(color: c.ink))),
                if (onDelete != null)
                  IconButton(
                    key: ValueKey('vac_delete_${ad.id}'),
                    tooltip: context.tr('delete'),
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.delete_outline_rounded, color: c.danger),
                    onPressed: onDelete,
                  ),
              ]),
              if (v.employerName.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(v.employerName, style: TextStyle(color: c.ink2)),
              ],
              const SizedBox(height: 6),
              Text(
                v.salaryLabel(context.tr),
                key: ValueKey('vac_salary_${ad.id}'),
                style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  if (v.schedule.isNotEmpty) context.tr(JobVacancy.scheduleKey(v.schedule)),
                  if (district.isNotEmpty) district,
                ].join(' · '),
                style: TextStyle(color: c.ink2, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

