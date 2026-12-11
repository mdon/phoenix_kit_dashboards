"use strict";

// Times relative to the viewer and to an instant (world clock, countdown,
// "5 minutes ago"): the pure functions behind DashboardLiveTime's new formats.
// Run with TZ=UTC semantics checked through explicit zones where it matters.

const test = require("node:test");
const assert = require("node:assert/strict");

global.window = { PhoenixKitDashboardsHooks: {} };
const lt = require("../../priv/static/assets/phoenix_kit_dashboards.js");

test("a zone's offset follows daylight saving", () => {
  assert.equal(lt.ltZoneOffset(Date.UTC(2026, 6, 1, 12), { tz: "Europe/Tallinn" }), 180);
  assert.equal(lt.ltZoneOffset(Date.UTC(2026, 0, 15, 12), { tz: "Europe/Tallinn" }), 120);
  assert.equal(lt.ltZoneOffset(Date.UTC(2026, 0, 15, 12), { tz: "Asia/Kolkata" }), 330);
  assert.equal(lt.ltZoneOffset(Date.UTC(2026, 0, 15, 12), { offset: -540 }), -540);
});

test("a wall time in a zone becomes the right instant, across DST too", () => {
  assert.equal(lt.ltWallToMs("2026-12-24T18:00", { tz: "Europe/Tallinn" }), Date.UTC(2026, 11, 24, 16, 0));
  assert.equal(lt.ltWallToMs("2026-07-01T09:30", { tz: "America/New_York" }), Date.UTC(2026, 6, 1, 13, 30));
  // The morning after Europe's spring change (29 March 2026).
  assert.equal(lt.ltWallToMs("2026-03-29T05:00", { tz: "Europe/Tallinn" }), Date.UTC(2026, 2, 29, 2, 0));
  assert.equal(lt.ltWallToMs("2026-12-24T18:00", { offset: 120 }), Date.UTC(2026, 11, 24, 16, 0));
  assert.equal(lt.ltWallToMs("2026-12-24T18:00:30", { tz: "UTC" }), Date.UTC(2026, 11, 24, 18, 0, 30));
  assert.equal(lt.ltWallToMs("next friday", { tz: "UTC" }), null);
  assert.equal(lt.ltWallToMs("", { tz: "UTC" }), null);
});

test("the day difference and its words", () => {
  // 22:00 UTC: already tomorrow in Tokyo, still today in New York (viewer in
  // the process's zone — the test fixes it through TZ below when not UTC).
  const ms = Date.UTC(2026, 11, 11, 22, 0);
  const here = new Date(ms);
  const viewerDate = Date.UTC(here.getFullYear(), here.getMonth(), here.getDate());
  const tokyo = Date.UTC(2026, 11, 12);
  assert.equal(lt.ltDayDiff(ms, { tz: "Asia/Tokyo" }), Math.round((tokyo - viewerDate) / 86400000));
  assert.equal(lt.ltDayLabel(1, "en"), "tomorrow");
  assert.equal(lt.ltDayLabel(-1, "en"), "yesterday");
  assert.equal(lt.ltDayLabel(0, "en"), "");
  assert.equal(lt.ltDayLabel(1, "et"), "homme");
});

test("the hour difference reads +7h, -5.5h, nothing when equal", () => {
  assert.equal(lt.ltDiffLabel(420, "en"), "+7h");
  assert.equal(lt.ltDiffLabel(-330, "en"), "-5.5h");
  assert.equal(lt.ltDiffLabel(0, "en"), "");
});

test("a countdown splits into days and a clock, and counts up once past", () => {
  const now = Date.UTC(2026, 11, 11, 12, 0, 0);
  const c = lt.ltCountdown(now, now + ((12 * 24 + 4) * 3600 + 3 * 60 + 12) * 1000, "en");
  assert.deepEqual(
    { past: c.past, days: c.days, long: c.daysLong, short: c.daysShort, hm: c.hm, sec: c.sec },
    { past: false, days: 12, long: "12 days", short: "12d", hm: "04:03", sec: ":12" }
  );
  const one = lt.ltCountdown(now, now + 86400000 + 5000, "en");
  assert.equal(one.daysLong, "1 day");
  const under = lt.ltCountdown(now, now + 59000, "en");
  assert.equal(under.daysLong, "");
  assert.equal(under.hm + under.sec, "00:00:59");
  const since = lt.ltCountdown(now, now - 3661000, "en");
  assert.equal(since.past, true);
  assert.equal(since.hm + since.sec, "01:01:01");
  assert.equal(lt.ltCountdown(now, now, "en").past, false);
  assert.equal(lt.ltCountdown(now, now + 3 * 86400000, "ru").daysLong, "3 дня");
});

test("relative times pick a unit and speak the language", () => {
  const now = Date.UTC(2026, 11, 11, 12, 0, 0);
  assert.equal(lt.ltRelative(now, now - 10000, "en"), "now");
  assert.equal(lt.ltRelative(now, now - 5 * 60000, "en"), "5 minutes ago");
  assert.equal(lt.ltRelative(now, now + 2 * 3600000, "en"), "in 2 hours");
  assert.equal(lt.ltRelative(now, now - 86400000, "en"), "yesterday");
  assert.equal(lt.ltRelative(now, now - 3 * 86400000, "et"), "3 päeva eest");
});

test("a fixed instant's date and time in the zone", () => {
  const ms = Date.UTC(2026, 11, 24, 16, 0);
  assert.equal(lt.ltDateTime(ms, { tz: "Europe/Tallinn" }, "en-GB", "24h"), "Thu 24 December at 18:00");
  assert.equal(lt.ltDateTime(ms, { offset: 120 }, "en-GB", "24h"), "Thu 24 December at 18:00");
});

test("an autumn wall time that happens twice is the earlier; a spring one that never happens moves forward", () => {
  // Tallinn, 25 October 2026: 03:30 happens at 00:30Z (EEST) and 01:30Z (EET).
  assert.equal(lt.ltWallToMs("2026-10-25T03:30", { tz: "Europe/Tallinn" }), Date.UTC(2026, 9, 25, 0, 30));
  // 29 March 2026: 03:30 does not exist; it is read with the winter offset (04:30 EEST).
  assert.equal(lt.ltWallToMs("2026-03-29T03:30", { tz: "Europe/Tallinn" }), Date.UTC(2026, 2, 29, 1, 30));
  assert.equal(lt.ltWallToMs("2026-07-01T09:30", { tz: "Asia/Kathmandu" }), Date.UTC(2026, 6, 1, 3, 45));
});

test("relative times round by size: 90 minutes is 2 hours either way", () => {
  assert.equal(lt.ltRelative(0, 5400000, "en"), "in 2 hours");
  assert.equal(lt.ltRelative(5400000, 0, "en"), "2 hours ago");
});
