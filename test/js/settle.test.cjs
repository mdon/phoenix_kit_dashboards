"use strict";

// The drag preview's push-and-compact (`settle` in the hook bundle) against
// the SAME cases as the server's Grid.settle/3 (test/settle_test.exs reads
// settle_cases.json too), so the preview and the stored layout cannot drift.

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

global.window = { PhoenixKitDashboardsHooks: {} };
const { settle, rectsOverlap } = require("../../priv/static/assets/phoenix_kit_dashboards.js");

const cases = JSON.parse(fs.readFileSync(path.join(__dirname, "settle_cases.json"), "utf8"));

for (const c of cases) {
  test("settle: " + c.name, () => {
    const got = settle(c.items, c.cols, c.pinned);
    assert.deepEqual(
      got.map((p) => ({ id: p.id, x: p.x, y: p.y, w: p.w, h: p.h })),
      c.expect
    );
  });
}

test("settle never overlaps and leaves nothing able to rise", () => {
  let seed = 7;
  const rnd = (n) => {
    seed = (seed * 1103515245 + 12345) % 2147483648;
    return seed % n;
  };
  for (let run = 0; run < 300; run++) {
    const cols = [4, 12, 64][rnd(3)];
    const n = 1 + rnd(9);
    const items = [];
    for (let i = 0; i < n; i++) {
      const w = 1 + rnd(cols);
      items.push({ id: "w" + i, x: rnd(cols - w + 1), y: rnd(31), w: w, h: 1 + rnd(12) });
    }
    const pinned = rnd(2) ? items[rnd(n)].id : null;
    const out = settle(items, cols, pinned);
    for (const p of out) {
      const others = out.filter((q) => q.id !== p.id);
      assert.equal(rectsOverlap(p.x, p.y, p.w, p.h, others), false, "overlap in run " + run);
      assert.ok(p.y === 0 || rectsOverlap(p.x, p.y - 1, p.w, p.h, others), "could rise in run " + run);
    }
  }
});
