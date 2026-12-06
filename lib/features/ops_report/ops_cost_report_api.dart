import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

import 'ops_cost_report_models.dart';

/// «Харажатлар ҳисоботи» маълумоти — фақат `getOpsCostReport` callable орқали (default codebase,
/// us-central1). Коллекциялар клиентга ёпиқ (rules); рухсатни сервер текширади
/// (superadmin/admin ёки эга рақами).
abstract class OpsCostReportApi {
  Future<OpsCostReportBundle> load();
}

/// Хато тури — UI фойдаланувчи матнини танлайди; ички код фақат логда (25-банд).
enum OpsCostReportErrorKind { forbidden, failed }

class OpsCostReportException implements Exception {
  const OpsCostReportException(this.kind, this.code);
  final OpsCostReportErrorKind kind;

  /// Сервер ички коди (`OPS_REPORT_FORBIDDEN` …) ёки Firebase коди.
  final String code;

  @override
  String toString() => 'OpsCostReportException($kind/$code)';
}

class FirebaseOpsCostReportApi implements OpsCostReportApi {
  FirebaseOpsCostReportApi({FirebaseFunctions? functions}) : _functions = functions;

  final FirebaseFunctions? _functions;

  @override
  Future<OpsCostReportBundle> load() async {
    try {
      final res = await (_functions ?? FirebaseFunctions.instance)
          .httpsCallable('getOpsCostReport')
          .call<Object?>(<String, dynamic>{});
      final d = res.data;
      final map = d is Map ? d.map((k, v) => MapEntry(k.toString(), v)) : <String, dynamic>{};
      return OpsCostReportBundle.fromMap(map);
    } on FirebaseFunctionsException catch (e) {
      final details = e.details;
      final code = details is Map ? (details['code'] ?? e.code).toString() : e.code;
      debugPrint('[OpsCostReport] load failed: ${e.code}/$code');
      final denied = e.code == 'permission-denied' || e.code == 'unauthenticated';
      throw OpsCostReportException(
        denied ? OpsCostReportErrorKind.forbidden : OpsCostReportErrorKind.failed,
        code,
      );
    }
  }
}
