import 'package:flutter/material.dart';

import '../../core/utils/formatters.dart';
import 'screens/tutor_cabinet_screen.dart';
import 'screens/tutor_subjects_screen.dart';

/// «Ўқув марказлари ва репетиторлар» кириш нуқталари (эга 2026-11-28): бош саҳифа карточкаси, «＋» ва Кабинет.
/// Модуль дарвозаси (`tutors`) — чақирувчида (`HomeModuleGate`); телефонсиз фойдаланувчи кабинетга кира олмайди
/// ([onNeedPhone] — одатда `needPhoneForAction`).

/// Ўқитувчи кабинети (рўйхатдан ўтиш ёки таҳрирлаш).
Future<void> openTutorCabinet(BuildContext context, {required String phone, required VoidCallback onNeedPhone}) async {
  final id = canonicalPhoneId(phone);
  if (phoneDigits(id).length != 12) {
    onNeedPhone();
    return;
  }
  await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => TutorCabinetScreen(phone: id)));
}

/// Фанлар рўйхати (ҳамма учун, меҳмон ҳам кўради).
Future<void> openTutorsSection(BuildContext context, {required String phone, required VoidCallback onNeedPhone}) =>
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (ctx) => TutorSubjectsScreen(
        onOpenCabinet: () => openTutorCabinet(ctx, phone: phone, onNeedPhone: onNeedPhone),
      ),
    ));
