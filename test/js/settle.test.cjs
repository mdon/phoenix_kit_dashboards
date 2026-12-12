"use strict";

// The drag preview's free placement (`settle`) and Tidy up (`packUp`) in the
// hook bundle against the SAME cases as the server's Grid.settle/3 and
// Grid.pack_up/2 (test/settle_test.exs reads settle_cases.json too), so the
// preview and the stored layout cannot drift.

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

global.window = { PhoenixKitDashboardsHooks: {} };
const { settle, packUp, rectsOverlap } = require("../../priv/static/assets/phoenix_kit_dashboards.js");

const cases = JSON.parse(fs.readFileSync(path.join(__dirname, "settle_cases.json"), "utf8"));

for (const c of cases) {
  test(c.fn + ": " + c.name, () => {
    const got = c.fn === "pack_up" ? packUp(c.items, c.cols) : settle(c.items, c.cols, c.pinned);
    assert.deepEqual(
      got.map((p) => ({ id: p.id, x: p.x, y: p.y, w: p.w, h: p.h })),
      c.expect
    );
  });
}

function randomBoards(runs, check) {
  let seed = 7;
  const rnd = (n) => {
    seed = (seed * 1103515245 + 12345) % 2147483648;
    return seed % n;
  };
  for (let run = 0; run < runs; run++) {
    const cols = [4, 12, 64][rnd(3)];
    const n = 1 + rnd(9);
    const items = [];
    for (let i = 0; i < n; i++) {
      const w = 1 + rnd(cols);
      items.push({ id: "w" + i, x: rnd(cols - w + 1), y: rnd(31), w: w, h: 1 + rnd(12) });
    }
    check(items, cols, rnd(2) ? items[rnd(n)].id : null, run);
  }
}

test("settle never overlaps, keeps the pinned cell and never moves anything up", () => {
  randomBoards(300, (items, cols, pinned, run) => {
    const out = settle(items, cols, pinned);
    out.forEach((p, i) => {
      const others = out.filter((_q, j) => j !== i);
      assert.equal(rectsOverlap(p.x, p.y, p.w, p.h, others), false, "overlap in run " + run);
      assert.ok(p.y >= items[i].y, "moved up in run " + run);
      if (p.id === pinned) assert.equal(p.y, items[i].y, "pinned moved in run " + run);
    });
  });
});

test("packUp never overlaps and leaves nothing able to rise", () => {
  randomBoards(300, (items, cols, _pinned, run) => {
    const out = packUp(items, cols);
    out.forEach((p, i) => {
      const others = out.filter((_q, j) => j !== i);
      assert.equal(rectsOverlap(p.x, p.y, p.w, p.h, others), false, "overlap in run " + run);
      assert.ok(p.y === 0 || rectsOverlap(p.x, p.y - 1, p.w, p.h, others), "could rise in run " + run);
    });
  });
});
