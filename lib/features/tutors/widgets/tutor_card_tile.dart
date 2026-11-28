import 'package:flutter/material.dart';

import '../../../core/geo/geo_names.dart';
import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme/ava_tokens.dart';
import '../../../core/utils/formatters.dart';
import '../domain/tutor.dart';
import '../tutor_catalog.dart';

/// Ҳудуд матни: туман / вилоят / «Бутун Республика» (ўқитувчи танлаган кенглик).
String tutorAreaLabel(BuildContext context, TutorCard c) {
  final lang = context.contentLang;
  return switch (c.scope) {
    'republic' => context.tr('tutor_scope_republic_label'),
    'region' => GeoNames.region(c.regionId, lang, fallback: c.regionId),
    _ => GeoNames.district(c.districtId, lang, fallback: c.districtId),
  };
}

String _date(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

/// «Telegram обуначилари: 1 532 нафар (28.11.2026 ҳолатига)» / «Обуначилар сони ҳозирча аниқланмади».
/// Ҳавола бўлмаса — `null` (қатор кўрсатилмайди). Сон олинмаган бўлса «0» ЁЗИЛМАЙДИ (эга 2026-11-28).
String? tutorSubscribersLine(BuildContext context, TutorCard c) {
  if (c.telegram == null) return null;
  final n = c.subscribers;
  if (n == null) return context.tr('tutor_subs_unknown');
  final line = context.tr('tutor_subs_count').replaceAll('{n}', formatPrice(n));
  final at = c.subscribersCheckedAt;
  return at == null ? line : '$line ${context.tr('tutor_subs_as_of').replaceAll('{date}', _date(at.toLocal()))}';
}

/// Нарх қатори матни: «Якка дарс · офлайн — 50 000 сўм / соат», гуруҳда «(1 ўқувчи учун)».
String tutorPriceLine(BuildContext context, ({String lesson, String format, int price}) r) {
  final lesson = context.tr(r.lesson == 'group' ? 'tutor_price_group' : 'tutor_price_individual');
  final fmt = r.format == 'any' ? '' : ' · ${context.tr(tutorModeKey(r.format))}';
  final per = r.lesson == 'group' ? ' ${context.tr('tutor_price_per_student')}' : '';
  return '$lesson$fmt — ${formatPrice(r.price)} ${context.tr('tutor_sum')} ${context.tr('tutor_per_hour')}$per';
}

class TutorAvatar extends StatelessWidget {
  const TutorAvatar({super.key, required this.card, this.size = 56});

  final TutorCard card;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final initials = card.fullName.trim().split(RegExp(r'\s+')).take(2).map((w) => w.isEmpty ? '' : w[0]).join();
    final fallback = Center(
      child: Text(initials.toUpperCase(), style: TextStyle(fontWeight: FontWeight.w700, color: c.brandText, fontSize: size / 3)),
    );
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: ColoredBox(
          color: c.brandSoft,
          child: card.photoUrl.isEmpty
              ? fallback
              : Image.network(card.photoUrl, fit: BoxFit.cover, cacheWidth: (size * 3).round(),
                  errorBuilder: (_, __, ___) => fallback),
        ),
      ),
    );
  }
}

/// Ўқитувчи карточкаси (эга жадвали 2026-11-28): сурат, исм, фан(лар) + унвон, марказ ёки «Мустақил репетитор»,
/// ҳудуд, дарс шакли, Telegram обуначилари, соатлик нарх(лар), «Telegram каналига ўтиш ↗».
class TutorCardTile extends StatelessWidget {
  const TutorCardTile({super.key, required this.card, this.onTap, this.onTelegram});

  final TutorCard card;
  final VoidCallback? onTap;

  /// `null` бўлса тугма йўқ (ҳавола йўқ ёки кабинетдаги кўриниш).
  final VoidCallback? onTelegram;

  @override
  Widget build(BuildContext context) {
    final c = context.ava;
    final subjects = [for (final s in card.subjects) context.tr(tutorSubjectKey(s))].join(', ');
    final titles = [for (final t in card.titles) context.tr(tutorTitleKey(t))].join(' · ');
    final subs = tutorSubscribersLine(context, card);
    final rows = tutorPriceRows(card.prices);
    final muted = TextStyle(color: c.ink2, fontSize: 13);
    return Material(
      key: ValueKey('tutor_card_${card.id}'),
      color: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AvaRadius.card), side: BorderSide(color: c.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TutorAvatar(card: card),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(card.fullName, style: AvaText.homeCardTitle.copyWith(color: c.ink), maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(subjects, style: TextStyle(color: c.ink, fontWeight: FontWeight.w500)),
                  if (titles.isNotEmpty) Text(titles, style: muted),
                  // Фан бўйича сертификат/даража (эга 2026-11-29): «Инглиз тили · IELTS 7.5».
                  for (final cert in card.certificates)
                    Text(
                      '${context.tr(tutorSubjectKey(cert.subject))} · '
                      '${tutorCertLevelText(cert.type, cert.level, context.tr(tutorCertTypeKey(cert.type)))}',
                      key: ValueKey('tutor_cert_${card.id}_${cert.subject}'),
                      style: TextStyle(color: c.ink, fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  const SizedBox(height: 2),
                  Text(card.isCenter ? card.centerName : context.tr('tutor_independent'), style: muted),
                  Text('${tutorAreaLabel(context, card)} · ${context.tr(tutorModeKey(card.lessonMode))}', style: muted),
                ]),
              ),
            ]),
            if (rows.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final r in rows)
                Text(tutorPriceLine(context, r), key: ValueKey('tutor_price_${card.id}_${r.lesson}_${r.format}'),
                    style: TextStyle(color: c.ink, fontWeight: FontWeight.w600)),
            ],
            if (subs != null) ...[
              const SizedBox(height: 4),
              Text(subs, key: ValueKey('tutor_subs_${card.id}'), style: muted),
            ],
            if (onTelegram != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  key: ValueKey('tutor_tg_${card.id}'),
                  onPressed: onTelegram,
                  icon: const Icon(Icons.send_rounded, size: 18),
                  label: Text(context.tr('tutor_open_telegram')),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}
