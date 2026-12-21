import 'package:flutter/material.dart';

import '../../core/l10n/l10n_extension.dart';
import '../../core/widgets/opening_indicator.dart';
import '../home/home_market_nav.dart';
import 'models/wholesale_product.dart';
import 'models/wholesale_seller.dart';
import 'repositories/wholesale_sellers_repository.dart';
import 'screens/wholesale_market_screen.dart';
import 'screens/wholesale_product_form_screen.dart';

/// «＋» → «Улгуржи/Ишлаб чиқарувчи маҳсулотлари» (эга, 2026-11-13; аввал асосий
/// дўкондаги «Улгуржи» таби эди). Ичи — мавжуд [WholesaleSellerArea]: рўйхатдан
/// ўтиш, ҳолат, ўз маҳсулотлари, келган буюртмалар.
class WholesaleSellerScreen extends StatelessWidget {
  const WholesaleSellerScreen({
    super.key,
    required this.phone,
    this.market = WholesaleProduct.marketWholesale,
    @visibleForTesting this.body,
  });

  /// Каноник телефон — чақирувчи текширади.
  final String phone;

  /// Улгуржи (сукут) ёки Хитой — бозор экранидаги қизил «+» (7-босқич, 2026-11-15).
  final String market;

  /// Тест учун: Firestore'га уланадиган [WholesaleSellerArea] ўрнига.
  final Widget? body;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr(market == WholesaleProduct.marketChina
            ? 'wholesale_screen_title_china'
            : 'home_create_wholesale')),
      ),
      body: body ?? WholesaleSellerArea(phone: phone, market: market),
    );
  }
}

/// «+» босилгандан экран очилгунча (эга 2026-12-22): иккинчи босиш эътиборсиз.
bool _wholesaleOpening = false;

/// Тасдиқланган ва жўнатиш манзили бор сотувчи — [market] бозори маҳсулот формаси ДАРҲОЛ
/// (rules ҳам шуни талаб қилади: `wholesaleProductCreateOk`). Форма [WholesaleSellerScreen]
/// устида очилади: ёпилгач ёки сақлангач — ўз маҳсулотлари рўйхати, яна орқага —
/// чақирган экран. Бошқа ҳолатда (рўйхатдан ўтмаган, текширувда, рад этилган,
/// манзилсиз) — шу экраннинг ўзи (ўша ҳолат кўрсатилади).
///
/// Сотувчини ўқиб бўлмаса — форма эмас, экран (у ўз оқимини ўзи қайта уланади).
///
/// Эга 2026-12-22 («маҳсулот қўшиш секин очилади»): сотувчи ўқилгунча — бозор «+»идаги каби белги ва қайта босишдан
/// ҳимоя (иккита экран очилмасин).
Future<void> openWholesaleSeller(
  BuildContext context, {
  required String phone,
  String market = WholesaleProduct.marketWholesale,
  @visibleForTesting Future<WholesaleSeller?> Function(String phone)? loadSeller,
  @visibleForTesting WholesaleSellerScreen Function()? screenBuilder,
  @visibleForTesting Widget Function(WholesaleSeller seller)? formBuilder,
}) async {
  if (_wholesaleOpening) return;
  _wholesaleOpening = true;
  final indicator = showOpeningIndicator(context);
  WholesaleSeller? seller;
  try {
    seller = await (loadSeller ?? WholesaleSellersRepository().fetchByPhone)(phone);
  } catch (e) {
    debugPrint('[WholesaleSeller] load failed: $e');
  } finally {
    // Экран очилишидан ОЛДИН (белги янги саҳифа устида қолмасин).
    indicator?.remove();
    _wholesaleOpening = false;
  }
  if (!context.mounted) return;
  final screen = screenBuilder?.call() ?? WholesaleSellerScreen(phone: phone, market: market);
  final s = seller;
  if (s != null && s.isApproved && s.hasShipFrom) {
    await pushDetailOverMarket(
      context,
      market: screen,
      openDetail: () => Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) =>
            formBuilder?.call(s) ??
            WholesaleProductFormScreen(seller: s, market: market),
      )),
    );
    return;
  }
  await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen));
}
