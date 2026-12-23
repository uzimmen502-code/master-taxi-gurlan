import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

// «AVA ёрдамчиси» (эга 2026-12-23): луғатда топилмаган сўз — ФАҚАТ сўзнинг ўзи серверга (`robotReportUnknown`, номи
// сервер шартномасида ўзгармас). Ким ёзгани, телефон, ID юборилмайди; рақам/@/ҳавола бўлса умуман юборилмайди (PII
// бўлиши мумкин — сервер ҳам шу текширувни қилади). Жавоб кутилмайди: хато фойдаланувчига кўрсатилмайди.

abstract final class RobotUnknownReporter {
  static const callableName = 'robotReportUnknown';

  /// Юборувчи (тестда алмаштирилади). Сукут — default codebase callable (us-central1).
  static Future<void> Function(String word) sink = _callable;

  /// Шу сеансда юборилган сўзлар — бир сўз қайта-қайта юборилмайди (invocation харажати).
  static final _sent = <String>{};

  static final _space = RegExp(r'\s+');
  static final _digit = RegExp(r'\d');
  static final _link = RegExp(r'(https?:|www\.|\.(uz|com|ru|org|net|me)\b|t\.me)', caseSensitive: false);

  /// Юбориладиган шакл: кичик ҳарф, ортиқча бўшлиқсиз, ≤ 60 белги. PII бўлиши мумкин бўлса — `null`.
  static String? sanitize(String text) {
    final t = text.trim().toLowerCase().replaceAll(_space, ' ');
    if (t.isEmpty) return null;
    if (_digit.allMatches(t).length > 7 || t.contains('@') || _link.hasMatch(t)) return null;
    return t.length > 60 ? t.substring(0, 60).trim() : t;
  }

  /// Юбориб кутмайди (fire-and-forget).
  static void report(String text) {
    final w = sanitize(text);
    if (w == null || !_sent.add(w)) return;
    unawaited(() async {
      try {
        await sink(w);
        debugPrint('[Robot] action=report_unknown result=ok');
      } catch (e) {
        debugPrint('[Robot] action=report_unknown result=fail code=ROBOT_UNKNOWN_REPORT_FAILED');
      }
    }());
  }

  static Future<void> _callable(String word) async {
    await FirebaseFunctions.instance.httpsCallable(callableName).call<Object?>({'text': word});
  }

  @visibleForTesting
  static void resetForTest() {
    _sent.clear();
    sink = _callable;
  }
}
