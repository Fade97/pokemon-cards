// The free week (#270): each printing's headline price on the last seven days, written into the current price files
// next to today's price (`week`, see WeekPrices in src/price-data.ts). Days before today come from the daily snapshots,
// read like the history (history.ts); today's slot is the current price itself, so it always matches the headline.
//
// Read from the local copy of the published files on Vulcan, so it needs no R2 reads. Longer ranges stay Pro.

import type { CardPrice, DailyCents, WeekPrices } from "../src/price-data";
import { cents, eachSnapshotCard, readSnapshot, type Snapshot } from "./history";
import { daysBefore } from "./week-ago";

/** Slots per series: today and the six days before it. */
export const WEEK_SLOTS = 7;

interface CardWeek {
  cardmarket?: Record<string, DailyCents>;
  tcgplayer?: Record<string, DailyCents>;
}

const emptySeries = (): DailyCents => new Array<number | null>(WEEK_SLOTS).fill(null);

/** The past days' prices per card, collected from the snapshots of [now − 6, now − 1]. */
export class Week {
  /** The seven days, ascending, as `YYYY-MM-DD`; the last one is today. */
  readonly days: readonly string[];
  private readonly cards = new Map<string, CardWeek>();
  /** Snapshots added. */
  snapshots = 0;
  /** Past days whose snapshot could not be read, with the reason; their slots stay null. */
  readonly unreadable: string[] = [];

  constructor(now: Date) {
    this.days = Array.from({ length: WEEK_SLOTS }, (_, i) =>
      daysBefore(now, WEEK_SLOTS - 1 - i).toISOString().slice(0, 10),
    );
  }

  get start(): string {
    return this.days[0]!;
  }

  /** Adds one day's snapshot. A day outside the past six is ignored; today comes from the current prices. */
  add(day: Snapshot): void {
    const i = this.days.indexOf(day.date);
    if (i < 0 || i === WEEK_SLOTS - 1) return;
    const put = (id: string, market: keyof CardWeek, printing: string, value: unknown) => {
      const amount = cents(value);
      if (amount === null) return;
      let card = this.cards.get(id);
      if (!card) this.cards.set(id, (card = {}));
      // No prototype: a printing like "constructor" must not hit Object.prototype.
      ((card[market] ??= Object.create(null) as Record<string, DailyCents>)[printing] ??= emptySeries())[i] = amount;
    };
    eachSnapshotCard(day, ({ id, cardmarket, tcgplayer }) => {
      if (cardmarket) {
        put(id, "cardmarket", "normal", cardmarket.normal);
        put(id, "cardmarket", "holo", cardmarket.holo);
      }
      for (const variant of tcgplayer) put(id, "tcgplayer", variant.printing, variant.market);
    });
    this.snapshots++;
  }

  /** The card's week: the past days plus today's current headline prices. Undefined when no slot has a price. */
  of(price: CardPrice): WeekPrices | undefined {
    const past = this.cards.get(price.id);
    const today = WEEK_SLOTS - 1;
    const copy = (series: Record<string, DailyCents> | undefined) => {
      const result: Record<string, DailyCents> = Object.create(null);
      for (const [printing, values] of Object.entries(series ?? {})) result[printing] = [...values];
      return result;
    };
    const cardmarket = copy(past?.cardmarket);
    const tcgplayer = copy(past?.tcgplayer);

    const setToday = (owner: Record<string, DailyCents>, printing: string, value: unknown) => {
      const amount = cents(value);
      if (amount !== null) (owner[printing] ??= emptySeries())[today] = amount;
    };
    if (price.cardmarket) {
      setToday(cardmarket, "normal", price.cardmarket.normal?.trend);
      setToday(cardmarket, "holo", price.cardmarket.holo?.trend);
    }
    for (const [printing, variant] of Object.entries(price.tcgplayer?.variants ?? {})) {
      setToday(tcgplayer, printing, variant.market);
    }

    const week: WeekPrices = { start: this.start };
    const keep = (series: Record<string, DailyCents>) => {
      const kept = Object.entries(series).filter(([, values]) => values.some((v) => v !== null));
      return kept.length ? Object.fromEntries(kept) : undefined;
    };
    const cm = keep(cardmarket);
    const tp = keep(tcgplayer);
    if (cm) week.cardmarket = cm;
    if (tp) week.tcgplayer = tp;
    return cm || tp ? week : undefined;
  }
}

/** Builds [Week] for `now` from snapshots already in memory (any order; days outside the window are ignored). */
export function buildWeek(now: Date, snapshots: readonly Snapshot[]): Week {
  const week = new Week(now);
  snapshots.forEach((s) => week.add(s));
  return week;
}

/**
 * Reads the snapshots of the six days before `now` below `filesDir`, one at a time. Missing days stay null, and so do
 * days whose snapshot is unreadable (listed in `unreadable`), so one broken file costs one day, not the week.
 */
export async function readWeek(filesDir: string, now: Date): Promise<Week> {
  const week = new Week(now);
  for (let back = WEEK_SLOTS - 1; back >= 1; back--) {
    const date = daysBefore(now, back);
    try {
      const day = await readSnapshot(filesDir, date);
      // add() checks the columns before it records anything, so a bad snapshot leaves no partial day.
      if (day) week.add(day);
    } catch (e) {
      week.unreadable.push(`${date.toISOString().slice(0, 10)}: ${e instanceof Error ? e.message : String(e)}`);
    }
  }
  return week;
}
