import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/ride_age_range.dart';
import '../../repositories/ride_age_repository.dart';

/// Шаҳарлараро ёш оралиғи розилиги — БИР МАРТА сўраш (эга 2026-12-19).
///
/// Йўловчи — биринчи бронда (бронь ОЛДИДАН: сервер розиликни бронь пайтида `users/{uid}` дан ўқийди);
/// ҳайдовчи — биринчи рейс эълонидан КЕЙИН ([syncDriverRide] — ўз рейсига оралиқни ёзади).
///
/// Сўралмайди: телефон йўқ, `showAgeRange` аллақачон бор (true/false), шу қурилмада жавоб/ёпилган,
/// туғилган сана йўқ/нотўғри ёки ёш < 18. Ҳар қандай хато — жимгина ўтади: бронь/эълон ҲЕЧ ҚАЧОН тўхтамайди.
/// Варақ ёпилса (жавобсиз) — шу қурилмада қайта сўралмайди, серверга ҳеч нарса ёзилмайди (кўрсатилмайди).
Future<void> maybeAskRideAgeConsent(
  BuildContext context, {
  bool syncDriverRide = false,
  RideAgeRepository? repo,
  DateTime? now,
}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final uid = canonicalPhoneId(prefs.getString('user_phone') ?? '');
    if (uid.length < 12) return;
    final key = RideAgeRepository.prefsKey(uid);
    if (prefs.containsKey(key)) return;

    final r = repo ?? RideAgeRepository();
    final profile = await r.loadProfile(uid).timeout(const Duration(seconds: 4));
    if (profile == null) return;
    if (profile.consent is bool) {
      // Бошқа қурилмада (ёки профилда) жавоб берилган — қайта сўралмайди.
      await prefs.setString(key, profile.consent == true ? 'yes' : 'no');
      return;
    }
    if (!RideAgeRange.shouldAsk(storedConsent: profile.consent, birthDate: profile.birthDate, now: now)) {
      return;
    }
    if (!context.mounted) return;
    final answer = await showRideAgeConsentSheet(context);
    if (answer == null) {
      await prefs.setString(key, 'dismissed');
      return;
    }
    await r.saveConsent(uid, answer).timeout(const Duration(seconds: 6));
    await prefs.setString(key, answer ? 'yes' : 'no');
    if (syncDriverRide) {
      unawaited(r.syncDriverRide(uid).catchError((Object e) {
        debugPrint('[RideAge] RIDE_AGE_DRIVER_SYNC_FAILED: $e');
      }));
    }
  } catch (e) {
    debugPrint('[RideAge] RIDE_AGE_CONSENT_FAILED: $e');
  }
}

/// «Ёшингиз оралиғи … кўринсинми?» — `true` (Ҳа), `false` (Йўқ), `null` (ёпилди).
Future<bool?> showRideAgeConsentSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => const RideAgeConsentSheet(),
  );
}

class RideAgeConsentSheet extends StatelessWidget {
  const RideAgeConsentSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('ride_age_ask_title'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            context.tr('ride_age_ask_body'),
            style: const TextStyle(fontSize: 15, height: 1.35),
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            key: const ValueKey('ride_age_ask_yes'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.buttonFill,
              foregroundColor: AppColors.onPrimary,
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              context.tr('ride_age_ask_yes'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const ValueKey('ride_age_ask_no'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.tr('ride_age_ask_no')),
          ),
        ],
      ),
    );
  }
}
