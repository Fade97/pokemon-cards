# Historical Pokémon market prices

Checked 2026-12-14 for #270. The existing nightly archive starts on 2026-11-17.
The free chart uses that archive. The candidates below would extend the Pro history
before that date. No external data was imported into the service during this evaluation.

| Market | Source | Test against the current 151 mapping |
|---|---|---|
| TCGplayer, USD | [TCGCSV archive](https://tcgcsv.com/faq#price-archive), free daily files from 2024-02-08 | On 2024-02-08 and 2026-11-16, all 207 mapped cards had at least one matching product ID and printing with a market price. |
| Cardmarket, EUR | [Archived Pokémon Price Guides](https://web.archive.org/cdx/search/cdx?url=downloads.s3.cardmarket.com/productCatalog/priceGuide/price_guide_6.json&fl=timestamp,statuscode,length&filter=statuscode:200), intermittent daily captures from September 2026 | All 207 mapped products had a positive trend in the guides dated 2026-09-09, 2026-10-20 and 2026-11-16. |
| Cardmarket, EUR | [Community mirror](https://github.com/ZyzyThePizi/pokemon-price-data#historyshardjson), free per-product series from 2026-09-16 | [Product 733794](https://raw.githubusercontent.com/ZyzyThePizi/pokemon-price-data/main/history/794.json) has 54 observations before 2026-11-17. Its trends on 2026-10-20 and 2026-11-16 agree with the archived guides (€318.00 and €332.78). |

## Recommendation

1. For USD, download each required archive once and cache it per the
   [provider's FAQ](https://tcgcsv.com/faq). For example, extract
   `2026-11-16/3/23237/prices` from the [November 16 archive](https://tcgcsv.com/archive/tcgplayer/prices-2026-11-16.ppmd.7z).
   Join on `productId` and `subTypeName`, using `marketPrice`. Charizard ex 199/165
   (product 517045, Holofoil) was $285.96. Today's IDs provide a candidate mapping.
   Review products that changed identity or printing before accepting observations.
2. For EUR, start with the original archived guides. Deduplicate by the guide's
   `createdAt` and `idProduct`. Check the mirror for missing observations, verifying the source
   date where possible. Use `trend` for the printed card and `trend-holo` for reverse holo.
   Prices mix languages. Keep zero or missing prices absent. The isolated older captures
   cannot support a continuous chart.
3. Preserve external provenance separately from the nightly snapshots. Compare overlapping
   days, retain our own observations at the boundary, and merge earlier dates during the
   monthly rebuild so a rebuild cannot silently drop imported history. Version the Android
   month cache or invalidate previously empty months when introducing older data.
4. Keep these records out of the public seven-day field. TCGCSV grants implicit permission
   in its [FAQ](https://tcgcsv.com/faq#permission). The mirror has an MIT license, and the
   [official Cardmarket announcement](https://news.cardmarket.com/en/Magic/were-making-the-price-guide-and-product-catalogue-available-for-download)
   describes public downloads. None of these alone establishes all upstream rights to
   redistribute historical data in a paid service. Confirm those rights before publishing a backfill (see [#255](https://github.com/Fade97/pokemon-cards/issues/255)).

The coverage checks apply to the sampled dates and set only.
