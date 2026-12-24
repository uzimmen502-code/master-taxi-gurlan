import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'family_api.dart';
import 'family_view.dart';

/// Оила кўриниши + маҳаллий нусха (S1 пайванд 13, §22-16): охирги `getFamilyView` жавоби `fp` билан сақланади —
/// совуқ очилишда ва офлайнда бўш экран йўқ; кейин сервердан `knownFp` билан сўралади (ўзгармаган бўлса —
/// `notModified`, 4 ўқиш). Ёзиш амаллари (қўшиш, таҳрир…) кейин [refresh] чақиради.
class FamilyViewStore extends ChangeNotifier {
  FamilyViewStore({required this.uid, FamilyApi? api, Future<SharedPreferences> Function()? prefs})
      : api = api ?? FirebaseFamilyApi(),
        _prefs = prefs ?? SharedPreferences.getInstance;

  /// Каноник телефон (users/{uid}).
  final String uid;
  final FamilyApi api;
  final Future<SharedPreferences> Function() _prefs;

  /// Кеш калити (телефон бўйича — бир қурилмада бошқа ҳисобга ўтилса аралашмасин).
  static String cacheKey(String uid) => 'family_view_v1_$uid';

  FamilyView? _view;
  FamilyView? get view => _view;

  bool _loading = false;
  bool get loading => _loading;

  /// Охирги янгилашда хато (кеш бор бўлса экран уни кўрсатаверади).
  Object? _error;
  Object? get error => _error;

  bool _cacheRead = false;
  Future<void>? _inFlight;

  /// Кешни ўқийди (бир марта) ва сервердан янгилайди.
  Future<void> init() async {
    await _readCache();
    await refresh();
  }

  Future<void> _readCache() async {
    if (_cacheRead) return;
    _cacheRead = true;
    try {
      final raw = (await _prefs()).getString(cacheKey(uid));
      if (raw == null || raw.isEmpty) return;
      final m = jsonDecode(raw);
      if (m is Map && _view == null) {
        _view = FamilyView.fromMap(m);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[Family] action=cache_read result=error ${e.runtimeType}');
    }
  }

  /// Сервердан янгилаш. Бир вақтда фақат битта сўров (такрор чақирув — ўша сўровни кутади).
  Future<void> refresh() => _inFlight ??= _refresh().whenComplete(() => _inFlight = null);

  Future<void> _refresh() async {
    _loading = true;
    _error = null;
    notifyListeners();
    final sw = Stopwatch()..start();
    try {
      final known = _view?.fp ?? '';
      final res = await api.getFamilyView(knownFp: known.isEmpty ? null : known);
      if (res['notModified'] == true && _view != null) {
        debugPrint('[Family] action=getFamilyView result=not_modified durationMs=${sw.elapsedMilliseconds}');
        return;
      }
      final v = FamilyView.fromMap(res);
      _view = v;
      unawaited(_writeCache(v));
      debugPrint('[Family] action=getFamilyView result=ok rows=${v.rows.length} durationMs=${sw.elapsedMilliseconds}');
    } catch (e) {
      _error = e;
      debugPrint('[Family] action=getFamilyView result=error errorCode=${familyErrorCode(e)} ${e.runtimeType}');
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> _writeCache(FamilyView v) async {
    try {
      await (await _prefs()).setString(cacheKey(uid), jsonEncode(v.toMap()));
    } catch (e) {
      debugPrint('[Family] action=cache_write result=error ${e.runtimeType}');
    }
  }

  /// Авлодлар (§5.7; K2 — авлод рақами фақат шу ерда). `knownFp` ЮБОРИЛМАЙДИ: сервер `notModified` бўлса
  /// авлодларни қайтармайди (tree_family.js getFamilyView).
  Future<List<FamilyGenRow>> generations(String rootId) async {
    final res = await api.getFamilyView(generationsRootId: rootId);
    final g = res['generations'];
    return [
      if (g is List)
        for (final r in g)
          if (r is Map && '${r['id'] ?? ''}'.isNotEmpty) FamilyGenRow.fromMap(r),
    ];
  }

  @visibleForTesting
  void setViewForTest(FamilyView v) {
    _view = v;
    notifyListeners();
  }
}
