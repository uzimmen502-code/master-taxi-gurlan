# rel/149-srv — сервер ўзгаришлари рўйхати (C босқичи deploy режаси учун кириш)

> Сана: 2026-12-17. Branch: `rel/149-srv` (асос `feat/sm-price-index-srv` 572aae8e).
> Бирлаштирилди: `origin/feat/logistics-s0-srv` (37628919) → b01e102a, `origin/feat/digest-srv` (b8e3755c) → b7887a67,
> `origin/feat/ai-guest-status-srv` (6688992a) → 7cedd998. Учала merge ҳам зиддиятсиз (умумий файл йўқ).
> Бу ҳужжат — фақат РЎЙХАТ; deploy, production ўқиш/ёзиш ҚИЛИНМАГАН.
> Белгилар: CONFIRMED (кодда кўрилди) · INFERRED · PROPOSED · UNKNOWN (production'сиз текшириб бўлмайди).

> **RULES — ЭНГ МУҲИМ (CONFIRMED):** жонли Firestore rules манбаи — `feat/rules-liked-mirror` 361cabf7, бу branch
> ЭМАС. `rel/149-srv` нинг `firestore.rules` ини deploy қилиш махфийлик 1/2-қисм ва queue қоидаларини ОРҚАГА
> ҚАЙТАРАДИ. Дайжест rules блоклари (`district_digest`, `district_digest_meta`, `settings/daily_digest`,
> `shop_stats_total`) C босқичидан олдин rules-liked устига КЎЧИРИЛИШИ керак (3-бўлим).

Регион: `default` codebase (`functions/`) — кодда `region()` йўқ → firebase-functions сукути `us-central1` (CONFIRMED код);
`demand` codebase (`functions_demand/`) — `europe-west1` (`functions_demand/index.js` `REGION`, CONFIRMED код).

## 1. ЯНГИ Cloud Functions

| Ном | Codebase | Регион | Trigger | Манба | Изоҳ |
|---|---|---|---|---|---|
| `dailyDigestRun` | default | us-central1 | pubsub schedule `17 4 * * *`, `Asia/Tashkent`, timeout 300 с | functions/daily_digest.js:790 | «Бугун AVA'да» туман дайжести; `settings/daily_digest` йўқ = OFF (ёзувсиз). Аввалги `dailyDigestHourly` номи ҳеч қачон deploy қилинмаган |
| `getMyDigest` | default | us-central1 | https callable | functions/daily_digest.js:805 | «Сизни кутаётганлар» — фақат чақирувчиники, ≤ 15–18 ўқиш, 0 ёзиш |
| `getShipmentTracking` | demand | europe-west1 | https callable | functions_demand/index.js (`makeGetShipmentTracking`) | ҳар LEG ҳолати, курьер исми/машина/рақам/телефон — фақат жўнатувчи / боғланган қабул қилувчи / админ |
| `releaseLogisticsLeg` | demand | europe-west1 | https callable | functions_demand/index.js (`makeReleaseLogisticsLeg`) | курьер «Қайта топшираман» (посилкани ҳали олмаган бўлса), транзакция, идемпотент |

## 2. ЎЗГАРГАН Cloud Functions (хулқ ўзгарди)

| Ном | Codebase | Регион | Trigger | Нима ўзгарди |
|---|---|---|---|---|
| `fundShipmentEscrow` | default | us-central1 | callable | «очиқ ҳудуд» дарвозаси (`module_gate.moduleOpenInDistricts`, FAIL-CLOSED): жўнатиш ёки қабул тумани ёпиқ бўлса тўлов олинмайди (`zone_not_found`, `code LOGISTICS_REGION_CLOSED`) |
| `onLogisticsCustodyEvent` | default | us-central1 | firestore onCreate `custody_events/{eventId}` | «Jo'natma yetkazildi» хабари ОЛИБ ТАШЛАНДИ — энди demand `confirmDelivery` ёзади (3 тил, жўнатувчи + қабул қилувчи) |
| `smPriceIndexNightly` | default | us-central1 | pubsub schedule | `sm_price_index` / `sm_price_index_groups` қаторларига ихтиёрий `d` (энг арзон сотувчи тумани, «Гурландан») |
| `executeAccountDeletions` | default | us-central1 | pubsub `every 60 minutes` | янги қадам `delete_view_stats` (`shop_stats` кунлик + `shop_stats_total`, эски рақам ҳам) |
| `assistantGetStatus` | default | us-central1 | callable | меҳмон (аноним сессия, телефонсиз) энди `unauthenticated` эмас — фақат `{enabled, guest:true}` (сервер калити; ПИИ/лимит/пакет йўқ); auth йўқ — аввалгидек рад. `origin/feat/ai-guest-status-srv` 6688992a. Телефонли фойдаланувчига `priceSearch` = `{enabled` (фақат `priceSearchStage`), `dailyLimit: null` (= чексиз), `usedToday: 0}` — аввал `dailyLimit: 30`/ҳисоблагич (эга 2026-12-18; APK 148/149 иккала калитни `?? 0` билан ўқийди, UI'да ишлатмайди — CONFIRMED код) |
| `assistantPriceSearch` | default | us-central1 | callable | **Эга 2026-12-18** («Нарх қидириш ёпилмасин»; Plus ва кунлик чекловни «олиб ташла»): дарвоза — фақат телефонли фойдаланувчи (`requireUid`, аввалгидек) + `settings/assistant.priceSearchStage` (off/internal/public, ўзгармаган). AI чат калити `enabled`, Plus (`plus_required`) ва кунлик чегара (`price_search_limit`) ОЛИБ ТАШЛАНДИ; `users/{uid}/assistant_usage` ўқилмайди/ёзилмайди (транзакция йўқ). `priceSearchDailyLimit` калити ўқилади, лекин ишлатилмайди. Чат (`assistantChat`), AI асбоби `price.compare` (`ava_ai/tools/commerce.js`), пакетлар — ЎЗГАРМАГАН. Шу branch'да яна: `includeSupermarket: true` → AVA Супермаркет учинчи манба (merge 1ae8a3fa) |
| `quoteLogisticsOrder` | demand | europe-west1 | callable | «очиқ ҳудуд» дарвозаси (FAIL-CLOSED) |
| `createLogisticsOrder` | demand | europe-west1 | callable | «очиқ ҳудуд» дарвозаси (FAIL-CLOSED); идемпотент такрор — эски буюртма қайтади; Почта шартлари: `termsAcceptedAt` = СЕРВЕР вақти, янги `termsVersion` майдони (8-бўлим) |
| `createDemand` | demand | europe-west1 | callable | `demands.termsAcceptedAt` = СЕРВЕР вақти (клиент санаси фақат «рози: ҳа» белгиси); тури матн → Timestamp; схема ўзгармаган (9-бўлим) |
| `acceptLeg` | demand | europe-west1 | callable | посилка қадами хабари «курьер бириктирилди» |
| `scanHandover` | demand | europe-west1 | callable | хабар «олди» / «кейинги курьерга топширди» |
| `confirmDelivery` | demand | europe-west1 | callable | хабар «етказилди» (нақдда ҳам) |
| `adminReopenChainLeg` | demand | europe-west1 | callable | жўнатувчи + қабул қилувчига «курьер алмашмоқда» (`releaseLogisticsLeg` билан айни калит) |
| `listIncomingParcels` | demand | europe-west1 | callable | `{shipmentId}` режимида `legs[]` (курьер телефони билан) |
| `getRecipientLocation`, `getShipmentPins` | demand | europe-west1 | callable | `recipientRoleOf` → `linkedRecipientIdOf`: `shipment.recipientId` (Улгуржи/қайтиш) ҳам қабул қилувчи деб ҳисобланади (INFERRED таъсир) |

Хабарлар `admin_news` коллекциясига (`parcelStep_…` id, `create()` — такрорсиз) ёзилади; курьер машинаси манбаи —
`courier_documents/{uid12}`, бўш бўлса `users/{телефон}` (`functions_demand/notify/parcel_notify.js`).

`functions/module_gate.js` (+ нусха `functions_demand/core/module_gate.js`) — фақат ЯНГИ `moduleOpenInDistricts`;
мавжуд `moduleOpenFor` ўзгармаган. Бошқа функцияларда хулқ ўзгариши йўқ (лекин ҳар codebase deploy'и бутун пакетни янгилайди).

## 3. Firestore rules (`firestore.rules`, фақат шу 3 жой)

- `district_digest/{districtId}`, `district_digest_meta/{docId}` — `get`: `isAuth()`; `list`: `isAdmin()`; `write`: false.
- `settings/{docId}`: `daily_digest` — ўқиш фақат админ, клиент ёзиши йўқ.
- `shop_stats_total/{ownerPhone}` — `read, write: false`.
- `daily_digest_state/**` — match йўқ = клиентга ёпиқ.
- Ҳажм: манба 330016 B → deploy нусхаси 166510 B (чегара 262144, бўш 95634) — `build_firestore_rules.js --check`.
- `storage.rules`, `firebase.json` — ўзгармаган.
- **ДИҚҚАТ (CONFIRMED, git + хотира 2026-12-15):** жонли Firestore rules манбаи — `feat/rules-liked-mirror` 361cabf7
  (махфийлик 1/2-қисм, queue майдон турлари), бу lineage'нинг `firestore.rules` ЭМАС. Шунинг учун бу ердаги 5 та rules
  тести (privacy_wave1/2, queue_type, queue_sort_key_guard, marshrut_queue_positions) асос 572aae8e да ҳам айни сонлар
  билан йиқилади (merge сабаб эмас). Юқоридаги 4 та дайжест блоки rules-liked устига КЎЧИРИЛИБ, ўша ерда
  `daily_digest_rules` + build-rules текширилгандан кейингина deploy қилиниши керак; `rel/149-srv` нинг
  `firestore.rules` ини тўғридан-тўғри deploy қилиш махфийлик 2-қисмини орқага қайтаради.

## 4. Янги коллекциялар (фақат сервер ёзади)

`district_digest/{districtId}` · `district_digest_meta/national` · `daily_digest_state/main` (+ `hours/{h}`) ·
`shop_stats_total/{ownerPhone}`. Мавжуд коллекцияга янги ҳужжат тури: `admin_news/parcelStep_*`.

## 5. Индекслар

`firestore.indexes.json` ЎЗГАРМАГАН. `getMyDigest` ишлатадиган композитлар репода бор (CONFIRMED):
`tv_shop_items (status, searchTokens CONTAINS, createdAt DESC)`, `logistics_orders (ownerId, createdAt DESC)`,
`logistics_orders (recipient.phone, createdAt DESC)`. Production'да борлиги — UNKNOWN (C босқичида индекс рўйхати
билан солиштириш). `holiday_birthday_index` `ownerId ==` + `md in` — композитсиз (INFERRED).

## 6. Созлама ҳужжатлари

- ЯНГИ `settings/daily_digest` — `{stage off|internal|pilot|public, internalPhones[], pilotDistrictIds[], periodMinutes
  (сукут 1440), birthdayDays, version}`. Ҳужжат йўқ = OFF. Ёзиш — фақат консол/Admin SDK.
- Мавжуд, лекин энди ҲАЛ ҚИЛУВЧИ: `config/module_defaults` ⊕ `geo_district_modules/{districtId}` `logistics` модули —
  посилка нархи/яратиш/тўлов фақат ИККАЛА туман `enabled` бўлса. Конфиг йўқ/ўқилмаса — ЁПИҚ.

## 7. C босқичи учун хавфлар (PROPOSED текширувлар)

1. Deploy'дан ОЛДИН production'да `logistics` модули қайси туманларда `enabled` эканини кўриш (эга рухсати билан
   read-only) — акс ҳолда deploy'дан кейин барча посилкалар `zone_not_found` билан ёпилиши мумкин (UNKNOWN).
2. «Етказилди» хабари default'дан demand'га кўчди: default аввал, demand кейин чиқса — оралиқда хабар йўқ; demand аввал
   чиқса — оралиқда икки хабар. Иккаласини бир ойнада deploy қилиш (кетма-кетлик — эга қарори).
3. `fundShipmentEscrow` дарвозаси — эски буюртма тўлови ҳам рад бўлиши мумкин (`awaiting_payment`да қолади; кодда
   PROPOSED деб белгиланган — эга тасдиғи керак).
4. Rules — алоҳида командада, stripped нусхадан (`build/firestore_rules/firestore.rules`), ва фақат rules-liked
   (жонли 361cabf7) устига кўчирилган дайжест блоклари билан (3-бўлим) — B босқичидаги алоҳида иш, ҳали ҚИЛИНМАГАН.
5. `settings/daily_digest` йўқ = OFF — `dailyDigestRun` ҳеч нарса ёзмайди. Илова `district_digest`ни фақат янги
   rules билан ўқий олади — босқични rules deploy'идан КЕЙИН ёқиш (INFERRED тартиб).
6. Почта шартлари (8-бўлим): APK 149 ҳар доим тўғри шаклдаги версия юборади (`logistics_terms_v1_2026-12-17`, CONFIRMED
   `rel/149-app`), шунинг учун deploy тартиби муҳим эмас (INFERRED). Илова шарҳи «сервер `termsVersion`ни сақламайди»
   (`logistics_repository.dart`, `logistics_send_screen.dart`) бу deploy'дан кейин эскиради.
7. **Нарх қидируви (`assistantPriceSearch`, эга 2026-12-18) — C0 аудитда текшириш:** production
   `settings/assistant.priceSearchStage` қиймати (read-only, эга рухсати билан). `public` бўлмаса (йўқ = `off`), APK 149
   робот варағидаги «Қаердан олсам арзон?» тугмаси ҲАММАГА «ёпиқ» (`price_search_off`) жавоб беради — UNKNOWN. AI чат
   калитини (`enabled`) ўчириш энди нарх қидирувига таъсир қилмайди. Plus/кунлик чегара йўқлиги сабаб сўровлар сони
   фақат фойдаланувчи хулқига боғлиқ (ҳар сўров: 3 манбанинг ҳар бири ≤ `priceSearchFetchLimit` (сукут 60) номзод +
   дўкон/сотувчи/туман/тариф ўқишлари — INFERRED `price_search.js` + CF тест) — тезлик чегараси йўқ (PROPOSED: минутлик
   чегара, эга қарори).

## 8. Почта шартлари — сервер вақти + версия (эга «ҳа», 2026-12-18; CLAUDE.md 18-банд)

**What:** `createLogisticsOrder` (`functions_demand/api/logistics.js`, `termsAcceptanceOf`) клиентнинг `termsAcceptedAt`
қийматини фақат «рози: ҳа/йўқ» белгиси деб олади (`true` ёки бўш бўлмаган матн = ҳа). Сақланадиган `termsAcceptedAt` —
СЕРВЕР вақти (клиент санаси — ўтмиш/келажак/ўқилмайдиган — эътиборсиз). Янги майдон `logistics_orders.termsVersion`:
бўш эмас, ≤ 64 белги, `/^logistics_terms_v\d+_[0-9-]+$/` — тўғри шакл сақланади; бузуқ қиймат (бўш, узун, бошқа шакл,
матн эмас) → `invalid-argument`, `details.reason = terms_version_invalid` (янги reason, паритет фикстурасида), ҳеч нарса
ўқилмай/ёзилмай рад (идемпотентлик калити ҳам банд бўлмайди). Розиликсиз версия сақланмайди (`null`).
LEG (`demands/{legId}.termsAcceptedAt`) аввалгидек ORDER қийматидан кўчади — энди сервер вақти.
**Why:** клиент санасига ишониб бўлмайди; қайси шартлар матнига рози бўлингани исботланиши керак.
**Impact / backward compatibility:** эски APK (148) шартларни умуман юбормайди (CONFIRMED `deploy/apk-148r`) — унинг
буюртмалари аввалгидек ўтади, `termsAcceptedAt: null`, `termsVersion: null` (рад ЭТИЛМАЙДИ). Шартларни ҳамма учун
МАЖБУРИЙ қилиш — мажбурий янгиланишдан кейинги алоҳида C босқичи қарори (PROPOSED, ҳали қилинмаган).
Эски ҳужжатларда `termsVersion` йўқ — ўқувчилар `null` деб қабул қилиши керак; миграция керак эмас. Rules ўзгармаган
(`logistics_orders` — `write: false`, CONFIRMED). Буюртма учун алоҳида audit/history коллекцияси ЙЎҚ (CONFIRMED:
яратишда фақат ORDER/SHIPMENT/LEG/`route_plans`/идемпотентлик; `custody_events` — фақат handover'да).
Тестлар: `logistics_api.test.js` +3 (сохта сана → сервер вақти ORDER+LEG'да; 64 белги чегара; 12 хил бузуқ версия рад,
5 коллекция бўш; эски APK шартларсиз ўтади), паритет `docs.order` шакли (`termsVersion`).

## 9. createDemand — шартлар вақти серверда (эга «ҳа», 2026-12-18; CLAUDE.md 18-банд)

**What:** `createDemand` (`functions_demand/api/create_demand.js`) аввал клиент юборган `termsAcceptedAt` матнини
ўзгаришсиз `demands/{id}.termsAcceptedAt` га ёзарди. Энди клиент қиймати фақат «рози: ҳа/йўқ» белгиси — сақланадиган
қиймат СЕРВЕР вақти (`now`). Қоида битта манбада: янги `functions_demand/core/terms.js` (`termsAcceptedFlag`,
`termsAcceptanceOf`); `createLogisticsOrder` ҳам шуни ишлатади (хулқи ўзгармаган — 8-бўлим тестлари ўтади).
**Схема ўзгармаган (CONFIRMED):** `demand_input.schema.json` да `termsAcceptedAt` ихтиёрий, `format: date-time`;
`termsVersion` майдони ЙЎҚ (`additionalProperties: false` уни бугунгидек рад этади) — шунинг учун версия ЎЙЛАБ
ТОПИЛМАДИ ва сақланмайди. Бузуқ сана ҳам бугунгидек `invalid-argument`. Курьер учун «МАЖБУРИЙ» ёзуви фақат схема
изоҳида; кодда бундай талаб йўқ ва қўшилмади.
**Impact / backward compatibility:** шартларни юбормаган клиент — аввалгидек ўтади, `termsAcceptedAt: null`.
Майдон тури: эски ҳужжатларда ISO матн, янгиларида Firestore Timestamp. Ўқувчи йўқ (CONFIRMED grep: `lib/`,
`functions/`, `functions_demand/`, rules) — миграция керак эмас; кейин ўқувчи ёзилса, иккала турни қабул қилсин.
**Бошқа клиент `termsAcceptedAt` ёзувчилари (grep, CONFIRMED):** `functions_demand` да фақат шу иккаласи
(`create_demand.js`, `logistics.js`); `wholesale_return.js` ва ички Улгуржи жўнатмаси `null` ёзади. `functions/` да
`termsAcceptedAt` йўқ; оферта розиликлари (`supermarket.js` ҳамкор/фермер — `acceptedAtMs: now()`, `china_inquiries.js`
`consentAt: ts()`) аллақачон сервер вақтида. Тузатиладиган бошқа жой йўқ.
Тестлар: янги `terms.test.js` 7; `matching.test.js` +3 (сохта сана 1999/2099/ҳалол → сервер вақти — эски кодда
йиқилади; эски клиент → `null`; бузуқ сана/`true`/`termsVersion` бугунгидек рад, ҳеч нарса ёзилмайди). Demand соф
59 тўплам / 1246 passed / 0 хато; logistics emulator 9 тўплам 42/42 passed (порт 19650).

## 10. Ўчирилган ҳисобларнинг эски кўришлар статистикаси — бир марталик тозалаш (эга 2026-12-18, C режасига)

**What:** `functions/tools/cleanup_deleted_accounts_view_stats.js` — `delete_view_stats` қадамидан (b8e3755c, 2-бўлим
`executeAccountDeletions`) ОЛДИН ўчирилган ҳисоблардан қолган `shop_stats/{ownerPhone}_{yyyymmdd}` (кунлик) ва
`shop_stats_total/{ownerPhone}` ни ўчиради. Мезон ва тартиб қадам билан бир хил: кунлик `ownerPhone == uid12`, кейин жами.
**«Ўчирилган» белгиси (CONFIRMED, ҳисоб ўчириш оқими):** `account_deletions/{uid12}.status == 'DONE'` ВА `users/{uid12}`,
`users/{uid9}` қобиқ (`deleted: true`) ёки йўқ — `tools/backfill_tutor_pii_deleted.js` `decide()` чақирилади (нусха эмас).
Қайта рўйхатдан ўтиб тирилган ҳисоб тегилмайди (`skipped.revived` сони чиқади — уларнинг ўчиришдан олдинги эски сонлари
қолади; нима қилиш — эга қарори, PROPOSED). Эга рақами = `account_deletions` ID; қобиқдан кейин эски `users.phone`
(телефон алмаштирилган ҳисоб) сақланмайди — эски рақам остидаги статистика бу воситага кўринмайди (UNKNOWN).
`shop_stats_total` — бу релизнинг янги коллекцияси: production'да `dailyDigestRun` ёқилмагунча бўлмаслиги кутилади (INFERRED).
**Хавфсизлик:** сукут — эмулятор; production фақат `--project master-taxi-gurlan` билан (бошқа ном — рад); сукут DRY RUN —
фақат СОНЛАР (телефон чиқмайди); `--apply`: аввал тўлиқ backup NDJSON `functions/tools/backup/view_stats_cleanup_<project>_<ts>.ndjson`
(ID ларда телефон — PII, commit ҚИЛМАНГ; бу папка .gitignore да ЙЎҚ), кейин ≤ 400 тали batch'лар фақат backup'даги ҳужжатларга,
жараён логи, якунда текширув (ўчгани қайта ўқилади + режа қайта тузилади → қолган 0). Идемпотент. Rollback бор.
Ўқишлар (INFERRED): ҳар DONE сўровга ≈ 3 (ҳужжат, кунлик сўрови, жами) + статистикаси борларга 2 (`users`) + кунлик
ҳужжатлар сони; APPLY'да backup ва текширув учун яна ×2. Ёзув — фақат ўчириш.
Тест (B, эмулятор): `cleanup_deleted_accounts_view_stats_cf.test.js` 8/8 passed (CLI ҳимояси, режа, DRY RUN телефонсиз,
455 ҳужжат = 400 + 55 batch, backup мазмуни/Timestamp, идемпотентлик, rollback, бегона backup рад).

**Ишга тушириш (C босқичи — ФАҚАТ эга; `executeAccountDeletions` deploy'идан КЕЙИН, янги ўчиришлар қадам билан қамралсин):**
```
# 0) олдиндан: ADC (gcloud auth application-default login), FIRESTORE_EMULATOR_HOST ЎРНАТИЛМАГАН бўлсин
# 1) DRY RUN (фақат ўқийди, сонлар):
node functions/tools/cleanup_deleted_accounts_view_stats.js --project master-taxi-gurlan
# 2) APPLY (backup → ўчириш → текширув; охирида Backup йўли ва ROLLBACK буйруғи чиқади):
node functions/tools/cleanup_deleted_accounts_view_stats.js --project master-taxi-gurlan --apply
# 3) Текшириш: 1-буйруқни қайта — «kunlik=0, jami=0» кутилади
# Қайтариш (керак бўлса): аввал DRY RUN, кейин --apply
node functions/tools/cleanup_deleted_accounts_view_stats.js --project master-taxi-gurlan --rollback "<backup.ndjson>"
node functions/tools/cleanup_deleted_accounts_view_stats.js --project master-taxi-gurlan --rollback "<backup.ndjson>" --apply
# Эмулятор (B): cd functions; firebase emulators:exec --only firestore --project demo-view-stats-cleanup "node test/cleanup_deleted_accounts_view_stats_cf.test.js"
```
