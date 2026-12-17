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
| Эълонингизни бугун N киши кўрди | `shop_stats/{ownerPhone}_{yyyymmdd}` `{shopViews, productViews, …}` — фақат сервер ёзади (бир харидор × объект × кун = 1); doc get (1 ўқиш), кун калити `shop_stats.dayKey` | functions/shop_stats.js:16–17, 57; rules: фақат get | `day` — бир майдонли (авто) | CONFIRMED (бугун). «Жами» — эга 2026-12-17: кунлик ишда йиғилади (`shop_stats_total`, пастда «Кўришлар — жами»). `ads.views` фақат cheap_product (index.js:9670), `wholesale_products.views` — мижоз ошириши (ишончсиз) — ишлатилмайди |
| Юборган жўнатма (Гурлан → Тошкент, йўлда) / кутаётган жўнатма | `logistics_orders` `ownerId == caller` / `recipient.phone == caller`, `orderBy(createdAt desc).limit(1)`; ORDER `status` — empty/cancelled/closed/disputed/problem/delivered/in_transit/awaiting_payment/ready; жавобда фақат `orderId, role, status, from/to {regionId, districtId}` (телефон, исм, манзил, координата — ЙЎҚ) | ёзувчи functions_demand/api/logistics.js:768–785; ҳолат core/logistics.js:173–186; мавжуд ўқувчи `listIncomingParcels` api/logistics.js:3415–3417 (худди шу сўров) | `(ownerId, createdAt DESC)`, `(recipient.phone, createdAt DESC)` — МАВЖУД | CONFIRMED (prod'да ORDER 0 та — 12-17 аудит) |
| Яқин инсон туғилган кунига N кун | `holiday_birthday_index` `{ownerId, personId, md}` (исм йўқ), `ownerId == users doc id`, `md in [бугун..+birthdayDays]`, `limit(2)`; жавобда `personId` (илова исмни ўзининг `relatives` рўйхатидан олади) | functions/holiday.js:29 (BD_INDEX), :890–908 (onRelativeBirthdayIndex ёзади), :204 (birthdayMdTargets) | тенглик + `in` — бир майдонли индекслар бирлашмаси (INFERRED, композит керак эмас) | CONFIRMED (манба), INFERRED (индекс) |
| Персона («AVA'дан нима кутасиз?») | Кодда ЙЎҚ (`persona` — lib/functions'да топилмади). Илова 2–3 имкониятни танлашда ишлатади | — | — | UNKNOWN (onboarding-149 вазифаси) |

### Кўришлар — «бугун» ва «жами» (эга 2026-12-17, CONFIRMED; functions/daily_digest.js C бўлим)

Жавоб: `waiting.views = null` (бугун 0 — қатор яширилади) | `{today: {shop, product}, total?: {shop, product}}`
(`today` — аввалгидек; `total` йўқ — курсор эскирган, пастда).

Вариантлар (вазифа шарти: ҳар кўришда қўшимча ёзув ЙЎҚ):
- **Firestore `sum()` getMyDigest'да** — ўрнатилган SDK'да ЙЎҚ: `firebase-admin` 11.11.1 → `@google-cloud/firestore`
  6.8.0, `types/firestore.d.ts` да фақат `count()` (CONFIRMED). SDK'ни (firebase-admin 12+) янгилаш — ҳамма
  функцияларга таъсир, алоҳида қарор (PROPOSED). Бўлганда ҳам — ҳар чақирувда 1 агрегат ўқиш.
- **Кунлик ишда йиғиш — ТАНЛАНДИ.** 04:17 иши (шу lease ичида) кечагача бўлган `shop_stats` кунлик ҳужжатларини
  `day` бўйича битта оралиқ сўрови билан (саҳифа 1000, `select` 4 майдон) ўқиб, эга бўйича қўшади ва
  `shop_stats_total/{ownerPhone}` `{ownerPhone, shopViews, productViews, throughDay, updatedAt}`га ёзади; умумий курсор —
  `daily_digest_state/main.viewsThroughDay`. Нарх: кунига ≈ кеча кўрилган сотувчилар сони (S) ўқиш + S ёзиш (+ S ўқиш
  олдинги жами учун); getMyDigest — сотувчи бўлмаганга 0 қўшимча, бугун кўрилган сотувчига +1…3.
- Идемпотент (21-банд): эга ҳужжатидаги `throughDay` — шу кунгача қўшилган; узилган/қайта иш фақат ундан кейинги
  кунларни қўшади (C11 тести). Бир вақтдаги иш — дайжест lease'и (битта ғолиб).
- Миграция: алоҳида скрипт КЕРАК ЭМАС — биринчи иш (курсор йўқ) бутун тарихни ўзи йиғади, бир ишда ≤ 20 000 қатор,
  қолгани кейинги кунларда (кун чегарасида, C12 тести). Бу вақтда «жами» йўқ (фақат «бугун»).
- getMyDigest: жами = эга ҳужжати + оралиқ кунлар (max(курсор, эга `throughDay`) билан бугун орасида — одатда 0;
  00:00–04:17 да 1 кун — кечаги ҳужжат) + бугун. Оралиқ > 1 кун (иш тўхтаган) ёки курсор йўқ — `total` берилмайди,
  лог `VIEWS_TOTAL_STALE` (нотўғри «жами» кўрсатилмайди). Курсор instance кэшида фақат «кеча»га тенг бўлса.
- Rules: `shop_stats_total` — мижозга ёпиқ (ўқиш ҳам, ёзиш ҳам; DR7). Ресторан кўришлари (`restaurants/*/view_stats`)
  — киритилмаган (спец: эълон/дўкон кўришлари).
- Аккаунт ўчирилганда (эга 2026-12-17 «ҳа», CONFIRMED): `shop_stats` (кунлик, `ownerPhone` бўйича) ва
  `shop_stats_total` ўчирилади — `account_deletion_content.js` қадами `delete_view_stats` (`delete_public_content`дан
  кейин; аввал кунлик, кейин жами; эски рақам ҳам). Кунлик иш жамини транзакцияда фақат эганинг шу ишдаги охирги кунлик
  ҳужжати ҳали бор бўлса ёзади — ўчган ҳисобга жами қайта яратилмайди (`gone`, лог `VIEW_TOTALS_SOURCE_GONE`, телефонсиз).
  Аввал ўчирилган (DONE) ҳисобларнинг қолган статистикаси — бу қадам уларга ишламайди; тозалаш скрипти — PROPOSED.

## 2 ва 5. Туман янгиликлари ва имкониятлар — `dailyDigestRun` (functions/daily_digest.js `SOURCES`)

Жадвал (эга 2026-12-17, CONFIRMED): КУНИГА БИР МАРТА, 04:17 Тошкент (`17 4 * * *`, `Asia/Tashkent`) — «Хайрли тонг»
янги сонлар билан очилади. `periodMinutes` сукути 1440 (созлама йўқ = кунлик), давр Тошкент ярим тунида алмашади
(кечиккан ёки қўлда ишга туширилган тик шу кун — DONE). Ойна — 24 ТЎЛИҚ соат `[жорий соат − 24, жорий соат)`: 04:17
иши кеча 04:00 дан бугун 04:00 гача санайди, 04:00–04:17 — эртанги ишда (узилиш ҳам, такрор ҳам йўқ). Аввалги
`dailyDigestHourly` номи — ҳеч қачон deploy қилинмаган, `dailyDigestRun` га алмаштирилди.

Ҳар манба — БИТТА сўров `where(<created>, '>=', курсор соати).where(<created>, '<', жорий соат).select(...)` (бир
майдонли индекс; `firestore.indexes.json` fieldOverrides'да бу майдонлар ЎЧИРИЛМАГАН — 3087–3156 фақат
members/album/sm_lists/assistant_*), кўринувчанлик ва туман — хотирада. Калит: `news.*` — 2-бўлим, `opportunities.*` —
5-бўлим; «мамлакат» — `district_digest_meta/national`.

| Спец қатори | Калит | Манба: коллекция · вақт майдони · туман · кўринувчанлик | file:line | Ҳолат |
|---|---|---|---|---|
| Янги эълонлар | `news.ads` | `ads` · `createdAt` (serverTimestamp) · `districtId` · `status=='active'`, `type` ad/cheap_product | index.js:8822–8838 (submitJobAd), 9656–9672 (submitMarketAd); туман 1265–1286, 9475–9491 | CONFIRMED; cheap_product → «эълон» — INFERRED |
| Янги иш ўринлари / 5: «Янги ва мос иш ўринлари» | `news.jobs`, `opportunities.jobs` | `ads` `type=='work'` (вакансия — `vacancy` map, туман `vacancy.districtId` → `districtId`) | index.js:8806–8819; илова jobs_repository.dart:46–50, 104–106 | CONFIRMED (туман); «мос» (персона) — илова, UNKNOWN |
| Янги бизнеслар | `news.businesses` | `businesses` · `createdAt` · `districtId` (geo текширилади) · `status=='active'` | business_directory.js:153–155, 584, 820 | CONFIRMED |
| Янги маҳсулотлар | `news.products` | `tv_shop_items` · `createdAt` (мижоз serverTimestamp) · `districtId` (= бизнес тумани) · `status=='active'`, `kind!='service'` | илова tv_shop.dart:388, 398; business_product_form_screen.dart:780; tv_shop_repository.dart:382–388 | CONFIRMED |
| Арзонлашган маҳсулотлар | `news.priceDrops` | `tv_shop_items` · `priceSince` (иккинчи сўров) · `districtId` · active + `priceHistory` охирги нархи > `priceTracked` | product_promo.js:21, 240–251, 318–326 | CONFIRMED (майдонлар); «24 соатда икки марта арзонлашса — 2 ҳодиса» — INFERRED |
| Янги хизматлар ва савдо таклифлари | `news.services` | `ads` `type=='service'` + `tv_shop_items` `kind=='service'` | rules:932 (kind) | CONFIRMED; репетиторлар (`tutor_cards_v2` — createdAt йўқ, фақат updatedAt) — киритилмаган, PROPOSED |
| 5: Сармоясиз даромад топиш | — | Маълумот манбаи ЙЎҚ (эга 12-15: «＋ → онлайн дўкон → танишлар маҳсулоти» — фойдаланиш йўли, ҳисоб эмас); `sm_partners` = СМ ҳамкорлари реестри (`registeredAt`, `districtId`) | supermarket.js:3652–3684 | Сервер САНАМАЙДИ — эга қарори 2026-12-17 (пастда) |
| 5: Янги транспорт ва логистика таклифлари | `opportunities.transport` (мамлакат) | `yuk_listings` · `createdAt` (МИЖОЗ вақти) · туман ЙЎҚ (`from`/`to` матн) · `status=='active'` | rules:4761–4779; илова yuk_listings_repository.dart:26–27, 61 | CONFIRMED; `yuk_local_drivers` (туман, GPS) — киритилмаган, PROPOSED |
| 5: Шаҳарлараро қатновлар | — | `intercity_drivers` — `createdAt` ЙЎҚ (фақат updatedAt/tripStartedAt), `intercity_trips` — эски (staff), `schedules` — туман йўқ | schedules_repository.dart:329, 428–429; rules:3195 | Сервер САНАМАЙДИ — эга қарори 2026-12-17 (пастда); «created since» сўрови мумкин эмас |
| 5: Авиа ва темир йўл чипталари | — | Коллекция ЙЎҚ (фақат ташқи ҳавола / `air_tickets` карточкаси) | payment_provider_launcher.dart:78–81 | Сервер САНАМАЙДИ — эга қарори 2026-12-17 (пастда) |
| 5: Янги бизнес ҳамкорлари | — | Business Match коллекцияси ЙЎҚ | — | Сервер САНАМАЙДИ, илова ЯШИРАДИ — эга қарори 2026-12-17 (пастда) |
| 5: Янги таъминотчилар | `opportunities.suppliers` (мамлакат) | `wholesale_sellers` · `createdAt` · `approvalStatus=='approved'`, `sellingPaused!=true` | илова wholesale_seller.dart:111–113, 242 | CONFIRMED; кейин тасдиқланган сотувчи саналмаслиги мумкин (чекланиш) |
| 5: Ишлаб чиқарувчи завод ва фабрикалар | `opportunities.factories` (мамлакат) | `businesses` `category=='manufacturing'` (шу сўров) | factories.js:89, 101 | CONFIRMED; эга 2026-12-17: ҲАММА заводлар саналади (`producerVerification` шарти йўқ; фақат `status=='active'`) |
| 5: Манфаатли улгуржи савдо таклифлари | `opportunities.wholesale` (мамлакат) | `wholesale_products` · `publishedAt` (тасдиқланган пайт) · `status=='active'`, `market!='china'` | wholesale_product.dart:376–378; wholesale_products_repository.dart:168–185; туман — wholesale_geo.js:5–8 | CONFIRMED |

**Эга қарори 2026-12-17 (CONFIRMED) — сервер сонларидан ТАШҚАРИДА қоладиган йўналишлар:** шаҳарлараро қатновлар,
авиа ва темир йўл чипталари, янги бизнес ҳамкорлари ва «сармоясиз даромад» — `district_digest` / `national`
ҳужжатларида калити ЙЎҚ (`OPPORTUNITY_KEYS`дан олиб ташланди: `noCapital`, `intercity`, `tickets`, `partners`).
Илова: учтаси «Кун имконияти» маслаҳати сифатида (статик), бизнес ҳамкорлар — яширилади. Сабаб: ишончли «24 соатда
янги» манбаси йўқ (жадвалдаги изоҳлар). Таъсир: сервер ва индекс ўзгариши йўқ; илова бу калитларни кутмаслиги керак.
(Эслатма: «учтаси» — топшириқ матнида «first three» деб ёзилган, бизнес ҳамкорлар яширилгани учун шаҳарлараро, чипталар
ва сармоясиз даромад деб ўқилди — INFERRED, илова вазифасида эгадан тасдиқлансин.)

Чекланиш (CONFIRMED дизайн): кўринувчанлик соат қайта саналган пайтда текширилади; курсордан кейин тасдиқланган
(модерация) ёки яширилган ҳужжат сонда акс этмайди. Бу — янгиликлар сони, пул эмас. Аниқроқ керак бўлса — PROPOSED:
`ads`ни `publishedAt`/`moderatedAt` бўйича санаш.

## Индекслар

- Жадвал: янги композит индекс КЕРАК ЭМАС (ҳар манба — битта майдон бўйича оралиқ, бир майдонли авто индекс).
  «Жами» кўришлар: `shop_stats` `day` оралиғи + `orderBy(day)` — бир майдонли авто индекс (`firestore.indexes.json`да
  `shop_stats` учун fieldOverride ЙЎҚ — CONFIRMED).
- `getMyDigest`: ҳаммаси МАВЖУД — `tv_shop_items (status, searchTokens CONTAINS, createdAt DESC)`,
  `logistics_orders (ownerId, createdAt DESC)` ва `(recipient.phone, createdAt DESC)`; `favorites.addedAt` — авто;
  `holiday_birthday_index` `ownerId ==` + `md in` — композитсиз (тенглик сўрови, INFERRED; эмуляторда текширилмайди —
  deploy'дан олдин prod индекс рўйхати билан солиштириш).

## Нарх (37-банд)

- Жадвал (кунига 1 марта, 206 туман — туман сони нархга таъсир қилмайди): ҳар иш ≈ 3 (созлама, lease, release) + 7
  сўров (бўш бўлса ҳам 1 тадан) + охирги 24 соатнинг янги ҳужжатлари (N; кунлик режимда курсор ойнадан чиққан — пақир
  ўқиш йўқ). Кунига ≈ 10 + N ўқиш. Ёзиш: lease/release 2 + соатлик пақирлар ≤ 24 + эскилари ўчирилиши ≤ 24 + ўзгарган
  туман ҳужжатлари (≤ 206) — кунига ≤ ≈ 260.
- Илова: дайжест очилганда 2 get (`district_digest/{id}`, `district_digest_meta/national`), 1 соат кэш.
- `getMyDigest`: ≤ 15 ўқиш (users 1, ♥ 3 + маҳсулот 3, қидирув count 3, кўришлар 1, жўнатма 1 + 1, туғилган кун 2;
  эски 9 хонали ҳужжат — +1), 0 ёзиш. Бугун кўрилган сотувчига «жами» учун +1 (эга жами) + ≤ 1 (оралиқ кун) + ≤ 1
  (курсор, instance кэши) = ≤ 18.
- «Жами» кўришлар (кунлик иш): ≈ S ўқиш (кечаги кунлик ҳужжатлар) + S ўқиш (эга жамилари, `getAll`) + S ёзиш
  (S — кеча кўрилган сотувчилар; бўш кун — 1 сўров ўқиши).

## 3–4. Нархлар («<Вилоят>да бугун энг арзон», «Бошқа вилоятлар»)

| Қатор | Манба | Ҳолат |
|---|---|---|
| Вилоятда энг арзон | `sm_price_index/{regionId}` `rows [{g, v, u, p, n, s, id, p1?, p7?, d?}]` — functions/sm_price_index.js:84, 859; илова `lib/features/supermarket/data/sm_price_index_repository.dart:26,31` (1 ўқиш) | CONFIRMED |
| «Гурландан» белгиси | `rows[].d` — энг арзон таклиф сотувчисининг тумани (`sm_partners.districtId`, `smPartnerKey`) — 70ce0740 | CONFIRMED (сервер), илова — B4 |
| Бошқа вилоятлар | `sm_price_index_groups/{groupId}` `rows [{r, v, u, p, n, s, id, d?}]` — sm_price_index.js:564, 868; илова `sm_price_index_repository.dart:27,34` (ҳар гуруҳга 1 ўқиш) | CONFIRMED |
| Ўзгариш ↓3 % / ↑2 % | `p1` (кеча), `p7` (7 кун олдин) — sm_price_index.js:84 | CONFIRMED |

## 6. «Кун имконияти» — статик матн, илова томони (сервер манбаси йўқ). PROPOSED.

## Ҳужжат шакллари

- `district_digest/{districtId}` — `{districtId, schema: 1, windowHours: 24, asOf, news: {ads?, jobs?, businesses?, products?,
  priceDrops?, services?}, opportunities: {jobs?}, capped?}` — фақат сони > 0 калитлар; ҳамма 0 — ҳужжат ЙЎҚ.
- `district_digest_meta/national` — `{scope: 'national', schema, windowHours, asOf, news: {}, opportunities: {factories?,
  wholesale?, suppliers?, transport?}}`.
- `daily_digest_state/main` — `{cursorHour, hours[], hashes{}, nationalHash, lastPeriodKey, lastPeriodMinutes, lastRunAt,
  viewsThroughDay, lastStats{…, views}, leaseUntil?, leaseRunId?}`; `daily_digest_state/main/hours/{h}` — `{hour, schema,
  districts{}, national}`.
- `shop_stats_total/{ownerPhone}` — `{ownerPhone, shopViews, productViews, throughDay: 'yyyymmdd', updatedAt}` (фақат сервер).
- `settings/daily_digest` — `{stage, internalPhones[], pilotDistrictIds[], periodMinutes (60..1440, сукут 1440 — эга 2026-12-17), birthdayDays
  (1..14, сукут 7), version}`. Ҳужжат йўқ = OFF (ёзув ҳам, callable маълумоти ҳам йўқ).

## Эга жавоблари (2026-12-17, CONFIRMED)

1. Давр — КУНИГА БИР МАРТА: `periodMinutes` сукути 1440, жадвал 04:17 Тошкент, функция номи `dailyDigestRun`
   (2-бўлим боши). Сабаб: «Хайрли тонг» янги сонлар билан очилсин; нарх — кунига 1 иш.
2. Шаҳарлараро қатновлар, чипталар, бизнес ҳамкорлар, сармоясиз даромад — сервер санамайди (2/5-бўлим жадвали остида).
   Шаҳарлараро учун `intercity_drivers.createdAt` қўшиш — алоҳида қарор (ҳозир йўқ).
3. Ўз эълонини кўрганлар — «бугун» ВА «жами» (пастда, «Кўришлар — жами»).
4. Заводлар — ҲАММАСИ (тасдиқ шарти йўқ).
5. Созламалар экрани (админ панели) — кейинроқ; ҳозир иш йўқ (созлама — консол/Admin SDK).
