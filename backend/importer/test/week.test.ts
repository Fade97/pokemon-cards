import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import { snapshotKey, type CardPrice, type PriceShard } from "../../src/price-data";
import { SqliteDb } from "../db";
import type { Snapshot } from "../history";
import { publish, snapshot, type Sink } from "../publish";
import { buildWeek, readWeek, WEEK_SLOTS } from "../week";
import { readWeekAgo } from "../week-ago";

const NOW = new Date("2026-11-19T04:30:00.000Z");

const MAPPING_COLUMNS = ["tcgdexId", "cardmarketId", "tcgplayerId"];
const CARDMARKET_COLUMNS = [
  "idProduct", "low", "trend", "avg", "avg1", "avg7", "avg30",
  "holoLow", "holoTrend", "holoAvg", "holoAvg1", "holoAvg7", "holoAvg30", "priceDate",
];
const TCGPLAYER_COLUMNS = ["productId", "subType", "low", "mid", "high", "market", "directLow", "priceDate"];

/** A snapshot in the shape publish.ts writes, with only the columns the week reads filled in. */
function day(
  date: string,
  mapping: [string, number | null, number | null][],
  cardmarket: [number, number | null, number | null][],
  tcgplayer: [number, string, number | null][],
): Snapshot {
  return {
    version: 1,
    date,
    mapping: { columns: MAPPING_COLUMNS, rows: mapping },
    cardmarket: {
      columns: CARDMARKET_COLUMNS,
      rows: cardmarket.map(([id, trend, holo]) => [id, null, trend, null, null, null, null, null, holo, null, null, null, null, date]),
    },
    tcgplayer: {
      columns: TCGPLAYER_COLUMNS,
      rows: tcgplayer.map(([id, subType, market]) => [id, subType, null, null, null, market, null, date]),
    },
  };
}

/** A current price as readAllPrices returns it, with only the headline prices set. */
function current(
  id: string,
  cardmarket: { normal: number | null; holo: number | null } | null,
  tcgplayer: Record<string, number | null> | null,
): CardPrice {
  const points = (trend: number | null) =>
    trend === null ? null : { low: null, trend, avg: null, avg1: null, avg7: null, avg30: null };
  return {
    id,
    cardmarket: cardmarket && {
      productId: 1,
      currency: "EUR",
      mixedLanguages: true,
      priceDate: null,
      normal: points(cardmarket.normal),
      holo: points(cardmarket.holo),
    },
    tcgplayer: tcgplayer && {
      productId: 2,
      currency: "USD",
      priceDate: null,
      variants: Object.fromEntries(
        Object.entries(tcgplayer).map(([k, market]) => [k, { low: null, mid: null, high: null, market, directLow: null }]),
      ),
    },
  };
}

const PIKACHU = "sv03.5-025";
const MEW = "sv03.5-151";

describe("week prices", () => {
  it("has seven slots in cents from today − 6 to today, both markets, nulls for missing days and prices", () => {
    const week = buildWeek(NOW, [
      // Outside the window: before it, and today's snapshot (today comes from the current prices).
      day("2026-11-12", [[PIKACHU, 1001, 2001]], [[1001, 99, 99]], [[2001, "Normal", 99]]),
      day("2026-11-19", [[PIKACHU, 1001, 2001]], [[1001, 88, 88]], [[2001, "Normal", 88]]),
      // Out of order; Nov 14 and 16 have no snapshot. A 0 is no price.
      day(
        "2026-11-15",
        [[PIKACHU, 1001, 2001]],
        [[1001, 1.2, 0]],
        [[2001, "Normal", 0.8], [2001, "Reverse Holofoil", 1.6]],
      ),
      day(
        "2026-11-13",
        [[PIKACHU, 1001, 2001], [MEW, 1002, null]],
        [[1001, 1.1, 2.3], [1002, 17.6, null]],
        [[2001, "Normal", 0.7]],
      ),
      day("2026-11-18", [[PIKACHU, 1001, 2001]], [[1001, 1.26, null]], [[2001, "Normal", null]]),
      day("2026-11-17", [[PIKACHU, null, 2001]], [], [[2001, "Normal", 0.81]]),
    ]);

    expect(week.start).toBe("2026-11-13");
    expect(week.days).toEqual(["2026-11-13", "2026-11-14", "2026-11-15", "2026-11-16", "2026-11-17", "2026-11-18", "2026-11-19"]);
    expect(week.snapshots).toBe(4);

    const pikachu = week.of(current(PIKACHU, { normal: 1.3, holo: null }, { Normal: 0.85, Holofoil: null }))!;
    expect(pikachu).toEqual({
      start: "2026-11-13",
      cardmarket: {
        normal: [110, null, 120, null, null, 126, 130],
        holo: [230, null, null, null, null, null, null],
      },
      tcgplayer: {
        Normal: [70, null, 80, null, 81, null, 85],
        "Reverse Holofoil": [null, null, 160, null, null, null, null],
      },
    });
    for (const series of [...Object.values(pikachu.cardmarket!), ...Object.values(pikachu.tcgplayer!)]) {
      expect(series).toHaveLength(WEEK_SLOTS);
    }
    // Only a past price on one market: the other market is left out.
    expect(week.of(current(MEW, { normal: null, holo: null }, null))).toEqual({
      start: "2026-11-13",
      cardmarket: { normal: [1760, null, null, null, null, null, null] },
    });
    // Only today's price; and no price at all.
    expect(week.of(current("sv03.5-200", null, { Normal: 2 }))).toEqual({
      start: "2026-11-13",
      tcgplayer: { Normal: [null, null, null, null, null, null, 200] },
    });
    expect(week.of(current("sv03.5-201", { normal: null, holo: null }, { Normal: null }))).toBeUndefined();
  });

  it("aligns the calendar across a month and a year", () => {
    const week = buildWeek(new Date("2027-01-02T03:00:00Z"), [
      day("2026-12-27", [[PIKACHU, 1001, null]], [[1001, 1, null]], []),
      day("2026-12-31", [[PIKACHU, 1001, null]], [[1001, 2, null]], []),
      day("2027-01-01", [[PIKACHU, 1001, null]], [[1001, 3, null]], []),
    ]);
    expect(week.days).toEqual(["2026-12-27", "2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02"]);
    expect(week.of(current(PIKACHU, { normal: 4, holo: null }, null))?.cardmarket?.normal).toEqual(
      [100, null, null, null, 200, 300, 400],
    );

    const march = buildWeek(new Date("2028-03-01T00:00:00Z"), []);
    expect(march.start).toBe("2028-02-24");
    expect(march.days.at(-2)).toBe("2028-02-29");
  });

  it("keeps a printing named like an Object.prototype key", () => {
    const week = buildWeek(NOW, [day("2026-11-18", [[PIKACHU, null, 2001]], [], [[2001, "constructor", 1]])]);
    expect(week.of(current(PIKACHU, null, null))?.tcgplayer).toEqual({
      constructor: [null, null, null, null, null, 100, null],
    });
  });
});

describe("publish with week prices", () => {
  let dir: string | undefined;
  afterEach(() => {
    if (dir) rmSync(dir, { recursive: true, force: true });
    dir = undefined;
  });

  async function writeSnapshot(db: SqliteDb, filesDir: string, date: Date) {
    const path = join(filesDir, snapshotKey(date));
    mkdirSync(join(path, ".."), { recursive: true });
    writeFileSync(path, await snapshot(db, date));
  }

  it("reads the past six days' snapshots and adds the week next to weekAgo", async () => {
    dir = mkdtempSync(join(tmpdir(), "week-"));
    const db = new SqliteDb(":memory:");
    const at = "2026-11-10T00:00:00Z";
    db.sqlite.exec(`
      INSERT INTO cards VALUES ('${PIKACHU}', 'en', 'sv03.5', '025', 'Pikachu', '${at}');
      INSERT INTO cards VALUES ('${MEW}', 'en', 'sv03.5', '151', 'Mew', '${at}');
      INSERT INTO card_mapping VALUES ('${PIKACHU}', 1001, 2001, 'tcgdex', 'tcgdex', '${at}');
      INSERT INTO card_mapping VALUES ('${MEW}', 1002, NULL, 'tcgdex', 'tcgdex', '${at}');
      INSERT INTO cardmarket_prices (id_product, trend, holo_trend, price_date) VALUES (1001, 1.2, 2.4, '${at}');
      INSERT INTO tcgplayer_prices (product_id, sub_type, market, price_date) VALUES (2001, 'Normal', 0.8, '${at}');
    `);
    // Week-ago day and the first week day.
    await writeSnapshot(db, dir, new Date("2026-11-12T04:30:00Z"));
    await writeSnapshot(db, dir, new Date("2026-11-13T04:30:00Z"));
    db.sqlite.exec("UPDATE cardmarket_prices SET trend = 1.3 WHERE id_product = 1001");
    await writeSnapshot(db, dir, new Date("2026-11-16T04:30:00Z"));
    // A broken snapshot costs only its day.
    const broken = join(dir, snapshotKey(new Date("2026-11-17T00:00:00Z")));
    writeFileSync(broken, "not gzip");
    db.sqlite.exec("UPDATE cardmarket_prices SET trend = 1.5 WHERE id_product = 1001; UPDATE tcgplayer_prices SET market = 0.7");

    const week = await readWeek(dir, NOW);
    expect(week.snapshots).toBe(2);
    expect(week.unreadable).toHaveLength(1);
    expect(week.unreadable[0]).toMatch(/^2026-11-17: /);

    const files = new Map<string, Uint8Array>();
    const sink: Sink = { name: "memory", async put(key, body) { files.set(key, body); } };
    await publish(db, [sink], NOW, await readWeekAgo(dir, NOW), week);
    db.close();

    const shard: PriceShard = JSON.parse(new TextDecoder().decode(files.get("current/sv03.5.json")!));
    const pikachu = shard.cards[PIKACHU]!;
    expect(pikachu.cardmarket!.weekAgo).toEqual({ date: "2026-11-12", prices: { normal: 1.2, holo: 2.4 } });
    expect(pikachu.week).toEqual({
      start: "2026-11-13",
      cardmarket: {
        normal: [120, null, null, 130, null, null, 150],
        holo: [240, null, null, 240, null, null, 240],
      },
      tcgplayer: { Normal: [80, null, null, 80, null, null, 70] },
    });
    // Mew was never priced: no week key.
    expect(Object.keys(shard.cards[MEW]!).sort()).toEqual(["cardmarket", "id", "tcgplayer"]);
  });

  it("publishes as before without a week", async () => {
    const db = new SqliteDb(":memory:");
    const at = "2026-11-10T00:00:00Z";
    db.sqlite.exec(`
      INSERT INTO cards VALUES ('${PIKACHU}', 'en', 'sv03.5', '025', 'Pikachu', '${at}');
      INSERT INTO card_mapping VALUES ('${PIKACHU}', 1001, NULL, 'tcgdex', 'tcgdex', '${at}');
      INSERT INTO cardmarket_prices (id_product, trend, price_date) VALUES (1001, 1.2, '${at}');
    `);
    const files = new Map<string, Uint8Array>();
    const sink: Sink = { name: "memory", async put(key, body) { files.set(key, body); } };
    await publish(db, [sink], NOW, null, null);
    db.close();
    const shard: PriceShard = JSON.parse(new TextDecoder().decode(files.get("current/sv03.5.json")!));
    expect(shard.cards[PIKACHU]!.week).toBeUndefined();
  });
});
