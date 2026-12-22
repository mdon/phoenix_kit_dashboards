"use strict";

const test = require("node:test");
const assert = require("node:assert");
global.window = global.window || { PhoenixKitDashboardsHooks: {} };
const { pkFitRow, pkFitRowsFor } = require("../../priv/static/assets/phoenix_kit_dashboards.js");

test("rows grow to fill a tall window, never below 25px or above 45px", () => {
  assert.strictEqual(pkFitRow(1017, 30), 33);
  assert.strictEqual(pkFitRow(600, 30), 25);
  assert.strictEqual(pkFitRow(3000, 30), 45);
  assert.strictEqual(pkFitRow(1000, 0), 25);
  assert.strictEqual(pkFitRow(-5, 30), 25);
});

test("the automatic board takes the rows of the size its width selects", () => {
  const sizes = "0:75,640:41,900:30";
  assert.strictEqual(pkFitRowsFor(sizes, 380), 75);
  assert.strictEqual(pkFitRowsFor(sizes, 700), 41);
  assert.strictEqual(pkFitRowsFor(sizes, 1700), 30);
});
