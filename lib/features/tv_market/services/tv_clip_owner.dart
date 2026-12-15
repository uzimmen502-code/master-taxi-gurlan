import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../../../core/utils/formatters.dart' show phonesMatch;
import '../models/tv_clip.dart';

/// Эга калити (махфийлик 2-қисм, эга 2026-12-15, шартнома `docs/privacy2_contract.md` §1): оммавий эга калити —
/// Firebase Auth uid (`ownerUid`). Илова бошқа одамнинг телефонини фақат `revealContact` орқали олади; эгалик,
/// канал/дўкон очиш ва обуна — uid бўйича. Телефон бўйича солиштириш — ФАҚАТ ўтиш даври fallback'и: эски ҳужжатда
/// `ownerUid` ҳали йўқ (backfill кутилмоқда) бўлса. Cutoff'да (S7) fallback олиб ташланади.

/// Тест учун: жорий Auth uid (Firebase'сиз). `null` — ҳақиқий `FirebaseAuth`.
@visibleForTesting
String? Function()? tvMyAuthUidOverride;

/// Жорий фойдаланувчининг Firebase Auth uid'и; Firebase ишга тушмаган/сессия йўқ — ''. Аноним сессияда ҳам uid
/// бор, лекин у ҳеч қачон эга бўлмайди (сервер эга uid'ини фақат телефонли Auth фойдаланувчига беради).
String tvMyAuthUid() {
  final o = tvMyAuthUidOverride;
  if (o != null) return (o() ?? '').trim();
  try {
    return (FirebaseAuth.instance.currentUser?.uid ?? '').trim();
  } catch (_) {
    return '';
  }
}

/// Икки эгалик ёзуви бир одамникими: иккаласида uid бўлса — фақат uid; акс ҳолда (эски ҳужжат) иккаласида
/// телефон бўлса — телефон; бирор томон номаълум — `false` (бегона нарса «ўзиники» бўлиб кўринмасин).
bool tvSameOwner({String aUid = '', String aPhone = '', String bUid = '', String bPhone = ''}) {
  final au = aUid.trim();
  final bu = bUid.trim();
  if (au.isNotEmpty && bu.isNotEmpty) return au == bu;
  final ap = aPhone.trim();
  final bp = bPhone.trim();
  if (ap.isNotEmpty && bp.isNotEmpty) return phonesMatch(ap, bp);
  return false;
}

/// Шу клип ўзимникими: uid маълум бўлса — uid бўйича; акс ҳолда (эски ҳужжат/v1) — телефон бўйича.
bool tvClipIsMine(TvClip clip, {required String mePhone, String? meUid}) =>
    tvSameOwner(aUid: clip.ownerUid, aPhone: clip.ownerPhone, bUid: meUid ?? '', bPhone: mePhone);
