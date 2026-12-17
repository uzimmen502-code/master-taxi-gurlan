# «Бугун AVA'да» — маълумот манбалари инвентари (2026-12-17)

Эга спецификацияси (CONFIRMED, 2026-12-17): 6 бўлим — 1 «Сизни кутаётганлар» (шахсий) · 2 «Ҳудудингиздаги янгиликлар»
(туман, 24 соат) · 3 «<Вилоят>да бугун энг арзон» · 4 бошқа вилоятлар («маълумот учун») · 5 «Сиз учун имкониятлар»
(9 йўналиш; илова сони > 0 бўлган 2–3 тасини кўрсатади) · 6 «Кун имконияти» (статик, илова). Шахсий — биринчи, кунлик
янгиланиш, бўш қатор яширилади, қизиқиш = ♥ + охирги қидирувлар + персона, тежов/тушум ҳисоблагичи ЙЎҚ.

Белгилар (47-банд): **CONFIRMED** — коддан (file:line) · **INFERRED** — кучли хулоса · **PROPOSED** — таклиф ·
**UNKNOWN** — топилмади (кодга киритилмаган).

Манба йўллари: сервер — `feat/digest-srv` (functions/, firestore.rules, firestore.indexes.json); илова — APK 148 коди
`origin/feat/wave2-base` (lib/).

## 1. «Сизни кутаётганлар» — `getMyDigest` (шахсий callable)

| Қатор | Манба (коллекция / майдон / сўров) | Мавжуд ўқувчи | Индекс | Ҳолат |
|---|---|---|---|---|
| ♥ кузатилган маҳсулот арзонлашди (14 000 → 12 500) | `users/{uid}/favorites` `{collection, itemId, price (сақлаш пайтидаги нусха), addedAt}`; `orderBy(addedAt desc).limit(3)` → `tv_shop_items` / `wholesale_products` ҳужжати (`getAll`, fieldMask status/price/priceTiers/priceSince); нарх — `product_promo.priceOf` | rules firestore.rules:1200 (`favCreateOk`, collection ∈ tv_shop_items/wholesale_products/realty_listings/ads); илова `lib/features/favorites/data/favorites_repository.dart:34,40` | addedAt — бир майдонли (авто) | CONFIRMED |
| Аввал қидирган (Cobalt) бўйича N янги эълон; қизиққан (тилла сирға) бўйича N таклиф | Илова юборади ≤ 3 сўз (`HomeSearchHistory` — ФАҚАТ қурилмада, SharedPreferences `home_search_history_v1`, kMax 10) → сервер `market_search_tokens.words` → энг узун сўз → `tv_shop_items` `status == active`, `searchTokens array-contains`, `createdAt >= now−24h`, `orderBy(createdAt desc)`, `count()`. Сўзлар сақланмайди/логга чиқмайди | `lib/features/home/controllers/home_search_history.dart` (kPrefKey, kMax); `ava_bubble_messages.dart:287` | `tv_shop_items (status, searchTokens CONTAINS, createdAt DESC)` — МАВЖУД | CONFIRMED; `ads` (cheap_product) қидируви киритилмаган — PROPOSED |
| Эълонингизни бугун N киши кўрди | ЖАДВАЛНИ ТЎЛДИРИШ — пастда «Агент инвентари» | | | |
| Юборган жўнатма (Гурлан → Тошкент, йўлда) / кутаётган жўнатма | `logistics_orders` `ownerId == caller` / `recipient.phone == caller`, `orderBy(createdAt desc).limit(1)`; жавобда фақат `orderId, role, status, from/to {regionId, districtId}` | | `(ownerId, createdAt DESC)`, `(recipient.phone, createdAt DESC)` — МАВЖУД | пастда |
| Яқин инсон туғилган кунига N кун | `holiday_birthday_index` `{ownerId, personId, md}` (исм йўқ), `ownerId == users doc id`, `md in [бугун..+birthdayDays]`, `limit(2)`; жавобда `personId` (илова исмни ўзининг `relatives` рўйхатидан олади) | functions/holiday.js:29 (BD_INDEX), :890–908 (onRelativeBirthdayIndex ёзади), :204 (birthdayMdTargets) | тенглик + `in` — бир майдонли индекслар бирлашмаси (INFERRED, композит керак эмас) | CONFIRMED (манба), INFERRED (индекс) |
| Персона («AVA'дан нима кутасиз?») | Кодда ЙЎҚ (`persona` — lib/functions'да топилмади). Илова 2–3 имкониятни танлашда ишлатади | — | — | UNKNOWN (onboarding-149 вазифаси) |

## 3–4. Нархлар («<Вилоят>да бугун энг арзон», «Бошқа вилоятлар»)

| Қатор | Манба | Ҳолат |
|---|---|---|
| Вилоятда энг арзон | `sm_price_index/{regionId}` `rows [{g, v, u, p, n, s, id, p1?, p7?, d?}]` — functions/sm_price_index.js:84, 859; илова `lib/features/supermarket/data/sm_price_index_repository.dart:26,31` (1 ўқиш) | CONFIRMED |
| «Гурландан» белгиси | `rows[].d` — энг арзон таклиф сотувчисининг тумани (`sm_partners.districtId`, `smPartnerKey`) — 70ce0740 | CONFIRMED (сервер), илова — B4 |
| Бошқа вилоятлар | `sm_price_index_groups/{groupId}` `rows [{r, v, u, p, n, s, id, d?}]` — sm_price_index.js:564, 868; илова `sm_price_index_repository.dart:27,34` (ҳар гуруҳга 1 ўқиш) | CONFIRMED |
| Ўзгариш ↓3 % / ↑2 % | `p1` (кеча), `p7` (7 кун олдин) — sm_price_index.js:84 | CONFIRMED |

## 6. «Кун имконияти» — статик матн, илова томони (сервер манбаси йўқ). PROPOSED.
