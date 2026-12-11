"use strict";

// The live-time logic the clock and live_time/1 run in the browser
// (ltParts / faceVars / ltLocale in the hook bundle). Node carries full ICU,
// so these are the same Intl results a browser gives.

const test = require("node:test");
const assert = require("node:assert/strict");

global.window = { PhoenixKitDashboardsHooks: {} };
const { ltParts, faceVars, ltOffsetLabel, ltLocale } = require("../../priv/static/assets/phoenix_kit_dashboards.js");

// 2026-07-01 09:05:07.250 UTC (summer) and 2026-01-15 09:05:07 UTC (winter).
const SUMMER = Date.UTC(2026, 6, 1, 9, 5, 7, 250);
const WINTER = Date.UTC(2026, 0, 15, 9, 5, 7, 0);

test("an IANA zone follows daylight saving", () => {
  const tallinn = { tz: "Europe/Tallinn" };
  assert.equal(ltParts(SUMMER, tallinn, "en-GB", "24h").hm, "12:05");
  assert.equal(ltParts(SUMMER, tallinn, "en-GB", "24h").offset, "GMT+3");
  assert.equal(ltParts(WINTER, tallinn, "en-GB", "24h").hm, "11:05");
  assert.equal(ltParts(WINTER, tallinn, "en-GB", "24h").offset, "GMT+2");
});

test("a fixed offset (a stored \"UTC+2\") has no daylight saving", () => {
  const p = ltParts(SUMMER, { offset: 120 }, "en-GB", "24h");
  assert.equal(p.hm, "11:05");
  assert.equal(p.sec, ":07");
  assert.equal(p.offset, "GMT+2");
  assert.equal(ltParts(SUMMER, { offset: 330 }, "en-GB", "24h").offset, "GMT+5:30");
  assert.equal(ltParts(SUMMER, { offset: -300 }, "en-GB", "24h").hm, "04:05");
});

test("12-hour time puts the day period apart", () => {
  const p = ltParts(SUMMER, { tz: "America/New_York" }, "en-US", "12h");
  assert.equal(p.hm, "05:05");
  assert.equal(p.period, "AM");
  assert.equal(ltParts(SUMMER, { tz: "UTC" }, "en-US", "24h").period, "");
});

test("dates read in the page's language", () => {
  assert.equal(ltParts(SUMMER, { tz: "UTC" }, "en-GB", "24h").dateLong, "Wednesday 1 July");
  assert.equal(ltParts(SUMMER, { tz: "UTC" }, "et", "24h").dateLong, "kolmapäev, 1. juuli");
  assert.match(ltParts(SUMMER, { tz: "UTC" }, "ru", "24h").dateLong, /среда, 1 июля/);
  assert.equal(ltParts(SUMMER, { tz: "UTC" }, "en-GB", "24h").dateShort, "1 Jul");
});

test("an unknown zone falls back to the viewer's own, and says so", () => {
  const p = ltParts(SUMMER, { tz: "Mars/Olympus_Mons" }, "en-GB", "24h");
  assert.equal(p.fallback, true);
  assert.match(p.hm, /^\d\d:\d\d$/);
});

test("the dial's phase: seconds into the half-day, hour and minute", () => {
  const v = faceVars(SUMMER, { tz: "Europe/Tallinn" }); // 12:05:07.25 → half-day 0:05:07
  assert.equal(v.s, 7.25);
  assert.equal(v.m, 5 * 60 + 7.25);
  assert.equal(v.h, 5 * 60 + 7.25);
  const w = faceVars(WINTER, { offset: 120 }); // 11:05:07
  assert.equal(w.h, 11 * 3600 + 5 * 60 + 7);
});

test("offset labels", () => {
  assert.equal(ltOffsetLabel(0), "GMT");
  assert.equal(ltOffsetLabel(-210), "GMT-3:30");
});

test("the page's language with the browser's region when they match", () => {
  assert.equal(ltLocale("en", "en-GB"), "en-GB");
  assert.equal(ltLocale("et", "en-US"), "et");
  assert.equal(ltLocale(null, "et-EE"), "et-EE");
});

test("the locale's own pattern is kept: fr-CA words, a day period first in ko/zh", () => {
  const at = Date.UTC(2024, 5, 15, 18, 30, 45);
  const fr = ltParts(at, { tz: "UTC" }, "fr-CA", "24h");
  assert.equal(fr.hm + fr.sec, "18 h 30 min 45 s");

  for (const loc of ["ko", "zh-CN"]) {
    const p = ltParts(at, { tz: "UTC" }, loc, "12h");
    assert.equal(p.periodFirst, true, loc);
    assert.equal(p.hm, "06:30", loc);
  }

  const us = ltParts(at, { tz: "UTC" }, "en-US", "12h");
  assert.equal(us.periodFirst, false);
  assert.equal(us.period, "PM");

  const fi = ltParts(at, { tz: "UTC" }, "fi", "24h");
  assert.equal(fi.hm + fi.sec, "18.30.45");
});
