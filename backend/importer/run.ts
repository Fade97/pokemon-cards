// Nightly price import on Vulcan: import into the local SQLite database, then publish the price files.
//
//   node dist/importer.mjs [--data <dir>] [--langs en,ja] [--sets-per-night 100] [--no-import] [--no-publish]
//                          [--rebuild-history]
//
// <data> (default ~/.local/share/pokemon-cards-prices) holds `prices.db` and `files/`, a local copy of
// everything published. With R2_ENDPOINT, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY and R2_BUCKET set, the files
// also go to R2, where the Worker reads them.
//
// The price files carry each printing's price of a week ago (free weekly direction, #186), read from the snapshots
// in `files/` of 7 to 10 days back, and its last seven daily prices (free week, #270), read from the snapshots of the
// six days before today plus today's prices.
//
// After the prices, the history files of the current month (Pro, #17) are rebuilt from the snapshots in `files/`.
// `--rebuild-history` rebuilds every month instead, e.g. after a format change; with `--no-import --no-publish` it
// does only that.
//
// Exit code 1 when a top-level job (nightly, tcgdex:<lang>, cardmarket, tcgcsv) or the publish failed, so the
// systemd unit shows up as failed; a failed single set or group is only logged and recorded in `import_runs`.

import { mkdirSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { parseArgs } from "node:util";
import { SqliteDb } from "./db";
import { monthsToRebuild, publishHistory, snapshotMonths } from "./history";
import { IMPORT_LANGS, LocalQueue, startNightly } from "./jobs/nightly";
import { DirSink, publish, R2Sink, type Sink } from "./publish";
import { readWeek, type Week } from "./week";
import { readWeekAgo, type WeekAgo } from "./week-ago";

const { values: args } = parseArgs({
  options: {
    data: { type: "string", default: process.env.POKEMON_PRICES_DIR ?? join(homedir(), ".local/share/pokemon-cards-prices") },
    langs: { type: "string", default: IMPORT_LANGS.join(",") },
    "sets-per-night": { type: "string", default: "100" },
    "no-import": { type: "boolean", default: false },
    "no-publish": { type: "boolean", default: false },
    "rebuild-history": { type: "boolean", default: false },
  },
});

const log = (line: string) => console.log(`${new Date().toISOString()} ${line}`);

async function main(): Promise<number> {
  mkdirSync(args.data, { recursive: true });
  const db = new SqliteDb(join(args.data, "prices.db"));
  const now = new Date();
  let exitCode = 0;

  if (!args["no-import"]) {
    const queue = new LocalQueue();
    const ctx = {
      db,
      queue,
      fetch: globalThis.fetch.bind(globalThis),
      now: () => new Date(),
      maxSetsPerNight: Number(args["sets-per-night"]) || 100,
    };
    await startNightly(ctx, args.langs.split(",").map((l) => l.trim()).filter(Boolean));
    await queue.drain(ctx, log);
    log(`import: ${queue.done} jobs done, ${queue.failed.length} failed${queue.failed.length ? `: ${queue.failed.join(", ")}` : ""}`);

    // The last attempt of each top-level job decides: a job that failed once and then succeeded on retry is ok.
    const { results: runs } = await db
      .prepare(
        `SELECT job, status, detail FROM import_runs
          WHERE id IN (SELECT MAX(id) FROM import_runs WHERE started_at >= ? AND job NOT LIKE '%-%' GROUP BY job)
          ORDER BY id`,
      )
      .bind(now.toISOString())
      .all<{ job: string; status: string; detail: string | null }>();
    for (const r of runs) log(`${r.job}: ${r.status} ${r.detail ?? ""}`);
    if (runs.some((r) => r.status === "failed")) exitCode = 1;
  }

  const filesDir = join(args.data, "files");
  const sinks: Sink[] = [new DirSink(filesDir)];
  if (!args["no-publish"] || args["rebuild-history"]) {
    const { R2_ENDPOINT, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY, R2_BUCKET } = process.env;
    if (R2_ENDPOINT && R2_ACCESS_KEY_ID && R2_SECRET_ACCESS_KEY && R2_BUCKET) {
      sinks.push(
        new R2Sink({
          endpoint: R2_ENDPOINT,
          accessKeyId: R2_ACCESS_KEY_ID,
          secretAccessKey: R2_SECRET_ACCESS_KEY,
          bucket: R2_BUCKET,
        }),
      );
    } else {
      log("publish: no R2 credentials, writing local files only");
    }
  }

  let published = false;
  const publishedAt = new Date();
  if (!args["no-publish"]) {
    // The free weekly direction (#186) is optional: without the week-ago snapshots the prices still go out.
    let weekAgo: WeekAgo | null = null;
    try {
      weekAgo = await readWeekAgo(filesDir, publishedAt);
      log(weekAgo ? `week ago: ${weekAgo.size} cards priced on ${weekAgo.date}` : "week ago: no snapshots, prices go out without");
    } catch (e) {
      log(`week ago failed, prices go out without: ${e instanceof Error ? e.message : String(e)}`);
    }
    // The free week (#270) is optional the same way.
    let week: Week | null = null;
    try {
      week = await readWeek(filesDir, publishedAt);
      log(`week: ${week.snapshots} of ${week.days.length - 1} past days from ${week.start} have a snapshot`);
      for (const line of week.unreadable) log(`week: skipped unreadable snapshot ${line}`);
    } catch (e) {
      log(`week failed, prices go out without: ${e instanceof Error ? e.message : String(e)}`);
    }
    try {
      log(`publish: ${await publish(db, sinks, publishedAt, weekAgo, week)}`);
      published = true;
    } catch (e) {
      log(`publish failed: ${e instanceof Error ? e.message : String(e)}`);
      exitCode = 1;
    }
  }

  // After the publish, so today's snapshot is in `files/`. The current prices never wait for the history.
  if (published || args["rebuild-history"]) {
    try {
      const months = args["rebuild-history"] ? await snapshotMonths(filesDir) : monthsToRebuild(publishedAt);
      log(`history: ${await publishHistory(filesDir, sinks, months, new Date())}`);
    } catch (e) {
      log(`history failed: ${e instanceof Error ? e.message : String(e)}`);
      exitCode = 1;
    }
  }

  db.close();
  return exitCode;
}

process.exitCode = await main();
