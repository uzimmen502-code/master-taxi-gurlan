import 'dart:async';

/// CDN жавоби шунча кечикса, Firestore заҳираси ҳам бошланади (тезлик аудити 12-14, P0-7).
///
/// Одатда CDN JSON ≈50–300 мс да келади ва Firestore'га умуман мурожаат бўлмайди (лента ўқиши 0). Аввал эса CDN
/// секин ёки осилиб қолса, 4 с timeout тугагунча кутилиб, кейингина Firestore сўралар эди. ESTIMATE: 700 мс —
/// совуқ уланишдаги CDN'нинг юқори чегараси; камайтирилса тезроқ, лекин Firestore ўқишлари кўпаяди.
const kTvCdnHedgeDelay = Duration(milliseconds: 700);

/// Лентанинг биринчи саҳифаси: CDN (асосий манба) ва Firestore (заҳира) параллел; қайси бири аввал ЯРОҚЛИ
/// жавоб берса — шу (натижада фақат биттаси тўлдирилган бўлади).
///
/// * CDN [hedge] ичида саҳифа берса — фақат у; Firestore чақирилмайди.
/// * CDN `null` берса (JSON йўқ/эскирган/формат/тармоқ) — Firestore дарҳол (аввалги қайтиш йўли).
/// * CDN [hedge]дан кечикса — Firestore ҳам бошланади; аввал келгани ишлатилади, кечроғи ташланади.
/// * Firestore хато берса — CDN кутилади; у ҳам бермаса — Firestore хатоси (экран «Қайта уриниш»ни кўрсатади).
Future<({C? cdn, F? firestore})> tvRaceFirstPage<C extends Object, F extends Object>({
  required Future<C?> Function() cdn,
  required Future<F> Function() firestore,
  Duration hedge = kTvCdnHedgeDelay,
}) {
  final done = Completer<({C? cdn, F? firestore})>();
  var fsStarted = false;
  var cdnSettled = false;
  Object? fsError;
  StackTrace? fsStack;

  void startFirestore() {
    if (fsStarted || done.isCompleted) return;
    fsStarted = true;
    Future.sync(firestore).then((v) {
      if (!done.isCompleted) done.complete((cdn: null, firestore: v));
    }, onError: (Object e, StackTrace st) {
      fsError = e;
      fsStack = st;
      if (cdnSettled && !done.isCompleted) done.completeError(e, st);
    });
  }

  void cdnFailed() {
    cdnSettled = true;
    if (done.isCompleted) return;
    final e = fsError;
    if (e != null) {
      done.completeError(e, fsStack);
    } else {
      startFirestore();
    }
  }

  final timer = Timer(hedge, startFirestore);
  Future.sync(cdn).then((v) {
    if (v == null) {
      cdnFailed();
      return;
    }
    cdnSettled = true;
    if (!done.isCompleted) done.complete((cdn: v, firestore: null));
  }, onError: (Object _) => cdnFailed());
  return done.future.whenComplete(timer.cancel);
}
