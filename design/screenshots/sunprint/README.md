# Sunprint on Android

The images pair Android 16 emulator captures, resized together for viewing. The device used a
402 × 850 dp window, default text size, English and German packs, and five English cards from 151.
The [Sunprint study](../../mockups/sunprint/index.html) uses illustrative prices. These captures use the
local Cardmarket and TCGplayer price archive through December 14, 2026. The test data lives on the emulator only.

- [Home](home.png) shows the default tab at full resolution. The empty Illustrations binder shows €0.00.
- [Collections and binder](collection.png) shows the default tab and the Kanto starters binder.
  Kanto starters (€534.98) and Trade binder (€203.14) share a Venusaur ex worth €101.91.
  Each binder includes that card. The €636.21 collection total counts it once across five copies.
  All five are secret cards, so the set shows zero filled base slots and five secrets.
- [Dark mode](dark.png) shows the collection overview and the Saved tab.
- [Owned and card detail](free.png) shows the individual card list and Charizard ex 199/165 with Pro disabled.
  The list uses the week-ago comparison. The detail uses seven daily prices from the local importer run.
- [Free weekly charts](weekly.png) shows the same card after tapping December 10 on Cardmarket and dragging
  to December 11 on TCGplayer. The emulator's free price cache was populated with the local importer's week
  values. Cached Pro months were present but the Pro switch was off.
- [Market selection](market.png) shows the comparison sheet and the same print valued in USD with the
  debug Pro switch and cached history. The collection still uses Cardmarket in EUR.
- [Public week after Pro refusal](charizard-week.png) shows Charizard ex 006/165 with two extra test copies,
  the local Pro switch on and no Pro token. Its seven public prices were loaded from the API into the emulator
  cache. The protected 1M request was refused. Switching back to 7D restored the plot.
- [Scanner setup and recognition](scan.png) shows camera permission and the number-reading stage.
- [Batch scanning](session.png) shows the live review count and expanded session after scanning
  Charizard ex and Blastoise ex. These are native captures with TCGdex images supplied through the
  Android emulator camera. The CPU emulator timed out reading the printed numbers, sending both
  to Review. The session value excludes pending cards.

To repeat the navigation, open Collection. Tap a binder or set to open it and use Back to return.
Tap **+** to create a binder. Select Owned, choose a card and swipe over the image. Back returns to the
same list. Tap the market label on an English print with two prices, select the other market,
then return to check the total. Tap the binder icon to reach the full manager and recaps.
