// Prebuilt LiveView hooks for phoenix_kit_dashboards, declared via `js_sources/0`.
// Core's `:phoenix_kit_js_sources` compiler concatenates this (IIFE-wrapped) into
// the host's `phoenix_kit_modules.js` and folds `window.PhoenixKitDashboardsHooks`
// into `window.PhoenixKitHooks`, so the hooks are in the host LiveSocket at
// construction and resolve on LiveView navigation.
//
// All hooks are progressive enhancement — both dashboard types stay operable
// without JS via the Settings modal inputs:
//   DashboardGridDrag    — grid cell placement (drag a widget to any free cell)
//   DashboardCatalogDrag — drag a widget type out of the catalog onto the canvas
//   DashboardFreeDrag    — pixel-canvas move (left/top px)
//   DashboardResize      — corner resize (cells in grid, px in pixel mode)
//   DashboardFreeFit / DashboardFitScreen / DashboardFullscreen
//                        — pixel-canvas fit, fit-to-screen, and fullscreen helpers
//   DashboardGridFit     — grows a grid board's rows to fill a tall window
//   DashboardVisibility  — reports viewport width so a dashboard mounts fitted
window.PhoenixKitDashboardsHooks = window.PhoenixKitDashboardsHooks || {};

(function () {
  "use strict";

  // Edge auto-scroll for drags: within 48px of the scroll pane's top/bottom
  // edge the pane scrolls every frame (a rAF loop — pointermove stops firing
  // while the pointer rests in the hot zone), speed scaling with depth. On a
  // wide-but-short screen this is the only way to reach the grid's lower
  // cells mid-drag. The retrack callback re-derives the drop target after
  // each scroll step, since the grid moved under the stationary pointer.
  function makeEdgeScroller(getPane, retrack) {
    var raf = null;
    var vel = 0;
    var lastEv = null;

    function step() {
      raf = null;
      var pane = getPane();
      if (!pane || !vel) return;
      var before = pane.scrollTop;
      pane.scrollTop += vel;
      if (pane.scrollTop !== before) retrack(lastEv);
      raf = requestAnimationFrame(step);
    }

    return {
      update: function (ev) {
        lastEv = ev;
        var pane = getPane();
        if (!pane) return;
        var r = pane.getBoundingClientRect();
        var zone = 48;

        if (ev.clientY < r.top + zone) {
          vel = -Math.min(16, Math.ceil((r.top + zone - ev.clientY) / 3));
        } else if (ev.clientY > r.bottom - zone) {
          vel = Math.min(16, Math.ceil((ev.clientY - (r.bottom - zone)) / 3));
        } else {
          vel = 0;
        }

        if (vel && !raf) raf = requestAnimationFrame(step);
      },
      stop: function () {
        vel = 0;
        lastEv = null;
        if (raf) {
          cancelAnimationFrame(raf);
          raf = null;
        }
      }
    };
  }

  // ── Pure cell geometry (no DOM) — one definition, shared by every hook and
  // unit-tested in Node (test/js/geom.test.mjs). Mirrors the server's
  // PhoenixKitDashboards.Grid so the preview, the drop, and the persisted
  // result always agree. ─────────────────────────────────────────────────────

  // Does the w×h rect at (x,y) overlap any blocker {x,y,w,h}? Was copy-pasted as
  // `collides`/`cellsCollide` three times.
  function rectsOverlap(x, y, w, h, blockers) {
    for (var i = 0; i < blockers.length; i++) {
      var b = blockers[i];
      if (x < b.x + b.w && b.x < x + w && y < b.y + b.h && b.y < y + h) return true;
    }
    return false;
  }

  // Clamp a requested cell span to the grid edge and grow-until-blocked (nearest
  // neighbour or edge stops it), width first at the pre-drag height then height —
  // the client half of the Grid.fit_size/8 invariant.
  function fitSpan(reqW, reqH, x, y, cols, rows, minW, minH, startH, blockers) {
    var w = Math.min(reqW, cols - x);
    var h = Math.min(reqH, rows - y);
    var probeH = Math.min(startH, h);
    while (w > minW && rectsOverlap(x, y, w, probeH, blockers)) w--;
    while (h > minH && rectsOverlap(x, y, w, h, blockers)) h--;
    return { w: Math.max(w, 1), h: Math.max(h, 1) };
  }

  // Push and compact — the client half of `PhoenixKitDashboards.Grid.settle/3`,
  // step for step, so the drag preview is exactly what the server stores.
  // `items` are {id, x, y, w, h}; `pinned` (an id or null) keeps the cell it
  // was given; every other widget, in reading order of its current cell (y,
  // x, id), takes the highest free row in its own columns; then everything
  // floats as high as it can. Returns new objects in the input order.
  var MAX_ROWS = 160;

  function toInt(v, d) {
    var n = typeof v === "number" ? v : parseInt(v, 10);
    return isFinite(n) ? Math.trunc(n) : d;
  }

  // Free placement (Grid.settle/3): the pinned widget keeps its cell; every
  // other one, in reading order, keeps its cell unless something placed
  // overlaps it, then moves DOWN to the first free row in its columns.
  function settle(items, cols, pinned) {
    var g = gridPrep(items, cols, pinned);
    var placed = g.pin ? [g.pin] : [];
    g.rest.slice().sort(byReading).forEach(function (it) {
      placed.push(drop(it, placed, false));
    });
    return g.inOrder(placed);
  }

  // Tidy up (Grid.pack_up/2): everything floats as high as it can, in
  // reading order, so the board has no holes.
  function packUp(items, cols) {
    var g = gridPrep(items, cols, null);
    // Twice: a widget that rose past an earlier one changes the reading order.
    var placed = [];
    g.rest.slice().sort(byReading).forEach(function (it) {
      placed.push(drop(it, placed, true));
    });
    var floated = [];
    placed.slice().sort(byReading).forEach(function (it) {
      floated.push(drop(it, floated, true));
    });
    return g.inOrder(floated);
  }

  function gridPrep(items, cols, pinned) {
    // Tracked by POSITION in `items` (`i`), so duplicate ids keep their own
    // cells — as the server does.
    var norm = items.map(function (it, i) {
      var w = Math.min(Math.max(toInt(it.w, 1), 1), cols);
      var h = Math.min(Math.max(toInt(it.h, 1), 1), MAX_ROWS);
      var x = Math.min(Math.max(toInt(it.x, 0), 0), cols - w);
      var y = Math.min(Math.max(toInt(it.y, 0), 0), MAX_ROWS - h);
      return { i: i, id: it.id, x: x, y: y, w: w, h: h };
    });
    var pin = null;
    var rest = [];
    norm.forEach(function (it) {
      if (pin === null && pinned != null && it.id === pinned) pin = it;
      else rest.push(it);
    });
    return {
      pin: pin,
      rest: rest,
      inOrder: function (placed) {
        var byIndex = [];
        placed.forEach(function (it) {
          byIndex[it.i] = { id: it.id, x: it.x, y: it.y, w: it.w, h: it.h };
        });
        return byIndex;
      }
    };
  }

  // Reading order; ties (only between overlapping input cells) by id, then
  // position. JS compares UTF-16 code units where the server compares
  // binaries; they agree for the ASCII (UUID) ids layouts carry.
  function byReading(a, b) {
    if (a.y !== b.y) return a.y - b.y;
    if (a.x !== b.x) return a.x - b.x;
    if (a.id !== b.id) return a.id < b.id ? -1 : 1;
    return a.i - b.i;
  }

  // The first free row in the widget's own columns: from the top (`up`, the
  // server's `rise`) or from its own row down (the server's `sink`). The
  // candidates are that start row and the bottom edges of placed widgets
  // sharing its columns; the deepest such edge is always free.
  function drop(it, placed, up) {
    var cands = [up ? 0 : it.y];
    placed.forEach(function (q) {
      var edge = q.y + q.h;
      if (q.x < it.x + it.w && it.x < q.x + q.w && (up || edge > it.y)) cands.push(edge);
    });
    cands.sort(function (a, b) {
      return a - b;
    });
    for (var k = 0; k < cands.length; k++) {
      if (!rectsOverlap(it.x, cands[k], it.w, it.h, placed)) {
        return { i: it.i, id: it.id, x: it.x, y: cands[k], w: it.w, h: it.h };
      }
    }
    return it;
  }

  // ── Live time (pure; the DashboardLiveTime / DashboardClockFace hooks below
  // use these). The BROWSER keeps the time: Intl carries the whole IANA zone
  // database, daylight saving included, so a city zone works without the
  // server having one.
  //
  // A zone config is {tz: "Europe/Tallinn"} (an IANA name), {tz: undefined}
  // (the viewer's own) or {offset: minutes} (a fixed offset — what clocks
  // stored before city zones; formatted in UTC from a shifted instant).

  var ltFormatters = {};

  // One cached Intl.DateTimeFormat per (locale, options): building one is the
  // expensive part. An unknown zone throws RangeError — the viewer's own zone
  // stands in, and `fallback` says so.
  function ltFormatter(locale, opts) {
    var key = (locale || "") + "|" + JSON.stringify(opts);
    if (ltFormatters[key]) return ltFormatters[key];
    var fmt;
    var fallback = false;
    try {
      fmt = new Intl.DateTimeFormat(locale || undefined, opts);
    } catch (e) {
      var o = {};
      for (var k in opts) if (k !== "timeZone") o[k] = opts[k];
      try {
        fmt = new Intl.DateTimeFormat(locale || undefined, o);
      } catch (e2) {
        // An option this engine does not know (Safari before 15.4 has no
        // timeZoneName "shortOffset"): no formatter; the caller does without.
        try {
          fmt = new Intl.DateTimeFormat(undefined, o);
        } catch (e3) {
          fmt = null;
        }
      }
      fallback = true;
    }
    ltFormatters[key] = { fmt: fmt, fallback: fallback };
    return ltFormatters[key];
  }

  function ltOffsetLabel(minutes) {
    if (!minutes) return "GMT";
    var a = Math.abs(minutes);
    var h = Math.floor(a / 60);
    var m = a % 60;
    return "GMT" + (minutes < 0 ? "-" : "+") + h + (m ? ":" + (m < 10 ? "0" : "") + m : "");
  }

  // The parts a widget shows, at epoch `ms`, in `zone`, for `locale` and
  // `hourCycle` ("auto" | "24h" | "12h"): {hm, sec, period, dateShort,
  // dateLong, offset, fallback}. `hm` is hours + the locale's separator +
  // minutes; `sec` the separator + seconds; `period` the day period or "".
  function ltParts(ms, zone, locale, hourCycle) {
    var fixed = zone && typeof zone.offset === "number";
    var at = new Date(fixed ? ms + zone.offset * 60000 : ms);
    var tz = fixed ? "UTC" : zone && zone.tz;
    var base = tz ? { timeZone: tz } : {};

    var timeOpts = Object.assign({ hour: "2-digit", minute: "2-digit", second: "2-digit" }, base);
    if (hourCycle === "24h") timeOpts.hourCycle = "h23";
    if (hourCycle === "12h") timeOpts.hourCycle = "h12";
    var t = ltFormatter(locale, timeOpts);
    var parts = t.fmt.formatToParts(at);

    // The locale's own pattern, kept: hours … minutes is `hm`, what follows
    // up to (and after) the seconds is `sec` — "18 h 30" + " min 45 s" in
    // fr-CA, "18:30" + ":45" in most. A day period stays apart, and some
    // languages (ko, zh) put it FIRST.
    var hm = "";
    var sec = "";
    var period = "";
    var periodFirst = false;
    var stage = 0; // 0 before the hour, 1 hours…minutes, 2 after the minutes
    parts.forEach(function (p, i) {
      var next = parts[i + 1];
      if (p.type === "dayPeriod") {
        period = p.value;
        if (stage === 0) periodFirst = true;
        return;
      }
      if (p.type === "literal" && next && next.type === "dayPeriod") return;
      if (p.type === "literal" && stage === 0) return;
      if (p.type === "hour") stage = 1;
      if (stage === 1) {
        hm += p.value;
        if (p.type === "minute") stage = 2;
      } else if (stage === 2) {
        sec += p.value;
      }
    });

    var short = ltFormatter(locale, Object.assign({ day: "numeric", month: "short" }, base));
    var long = ltFormatter(
      locale,
      Object.assign({ weekday: "long", day: "numeric", month: "long" }, base)
    );

    var offset = "";
    if (fixed) {
      offset = ltOffsetLabel(zone.offset);
    } else {
      try {
        var z = ltFormatter(locale, Object.assign({ timeZoneName: "shortOffset" }, base));
        if (z.fmt) {
          z.fmt.formatToParts(at).forEach(function (p) {
            if (p.type === "timeZoneName") offset = p.value;
          });
        }
      } catch (_e) {}
    }

    return {
      hm: hm.trim(),
      sec: sec.replace(/\s+$/, ""),
      period: period,
      periodFirst: periodFirst,
      dateShort: short.fmt.format(at),
      dateLong: long.fmt.format(at),
      offset: offset,
      fallback: t.fallback
    };
  }

  // The dial's phase at epoch `ms` in `zone`: seconds into the half-day, the
  // hour and the minute (fractions kept, so the second hand starts exactly).
  function faceVars(ms, zone) {
    var fixed = zone && typeof zone.offset === "number";
    var at = new Date(fixed ? ms + zone.offset * 60000 : ms);
    var tz = fixed ? "UTC" : zone && zone.tz;
    var f = ltFormatter("en-US", {
      hour: "numeric", minute: "numeric", second: "numeric", hourCycle: "h23",
      timeZone: tz || undefined
    });
    var h = 0, m = 0, s = 0;
    f.fmt.formatToParts(at).forEach(function (p) {
      if (p.type === "hour") h = parseInt(p.value, 10) % 24;
      if (p.type === "minute") m = parseInt(p.value, 10);
      if (p.type === "second") s = parseInt(p.value, 10);
    });
    var frac = (ms % 1000) / 1000;
    var secs = s + frac;
    return {
      h: (h % 12) * 3600 + m * 60 + secs,
      m: m * 60 + secs,
      s: secs
    };
  }

  // The locale to format in: the page's language (so names read in the UI's
  // language), with the browser's region when it speaks the same language —
  // "en" + "en-GB" formats as en-GB (24-hour, day before month), not as
  // en-US.
  function ltLocale(page, browser) {
    if (!page) return browser || undefined;
    var base = String(page).toLowerCase().split(/[-_]/)[0];
    if (browser && String(browser).toLowerCase().split(/[-_]/)[0] === base) return browser;
    return page;
  }

  // The zone config an element carries: data-zone "local" | an IANA name |
  // "offset" (with data-offset minutes).
  function ltZone(el) {
    var z = el.getAttribute("data-zone");
    if (z === "offset") return { offset: parseInt(el.getAttribute("data-offset"), 10) || 0 };
    if (!z || z === "local") return { tz: undefined };
    return { tz: z };
  }

  // ── Times relative to the viewer, and to an instant ─────────────────────

  // The wall clock in `zone` at epoch `ms`: {y, mo, d, h, mi, s} (24-hour).
  function ltWall(ms, zone) {
    var fixed = zone && typeof zone.offset === "number";
    var at = new Date(fixed ? ms + zone.offset * 60000 : ms);
    var tz = fixed ? "UTC" : zone && zone.tz;
    var f = ltFormatter("en-US", {
      year: "numeric", month: "numeric", day: "numeric",
      hour: "numeric", minute: "numeric", second: "numeric", hourCycle: "h23",
      timeZone: tz || undefined
    });
    var w = { y: 1970, mo: 1, d: 1, h: 0, mi: 0, s: 0 };
    f.fmt.formatToParts(at).forEach(function (p) {
      var v = parseInt(p.value, 10);
      if (p.type === "year") w.y = v;
      else if (p.type === "month") w.mo = v;
      else if (p.type === "day") w.d = v;
      else if (p.type === "hour") w.h = v % 24;
      else if (p.type === "minute") w.mi = v;
      else if (p.type === "second") w.s = v;
    });
    return w;
  }

  // The zone's offset from UTC at `ms`, in minutes (DST-aware).
  function ltZoneOffset(ms, zone) {
    if (zone && typeof zone.offset === "number") return zone.offset;
    var w = ltWall(ms, zone);
    var asUtc = Date.UTC(w.y, w.mo - 1, w.d, w.h, w.mi, w.s);
    return Math.round((asUtc - Math.floor(ms / 1000) * 1000) / 60000);
  }

  // A wall time "2026-12-24T18:00[:ss]" in `zone`, as an epoch instant — how
  // a countdown's target, stored as the clock on the wall where it happens,
  // becomes a moment. Null for anything else.
  function ltWallToMs(wall, zone) {
    var m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?$/.exec(String(wall || ""));
    if (!m) return null;
    var asUtc = Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +(m[6] || 0));
    if (zone && typeof zone.offset === "number") return asUtc - zone.offset * 60000;
    if (!zone || !zone.tz) {
      return new Date(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +(m[6] || 0)).getTime();
    }
    // The offsets a day either side are the two this wall time can have.
    // Ambiguous (autumn, it happens twice): the earlier, as the server and
    // JavaScript's Date choose. Missing (spring): the offset from before the
    // change, which moves it forward by the change, as Date does.
    var before = ltZoneOffset(asUtc - 86400000, zone);
    var after = ltZoneOffset(asUtc + 86400000, zone);
    var fits = [before, after]
      .map(function (off) { return asUtc - off * 60000; })
      .filter(function (t) {
        var w = ltWall(t, zone);
        return Date.UTC(w.y, w.mo - 1, w.d, w.h, w.mi, w.s) === asUtc;
      });
    if (fits.length) return Math.min.apply(null, fits);
    return asUtc - before * 60000;
  }

  // Whole days between the zone's date and the viewer's own date at `ms`:
  // 1 when it is already tomorrow there.
  function ltDayDiff(ms, zone) {
    var w = ltWall(ms, zone);
    var here = new Date(ms);
    var there = Date.UTC(w.y, w.mo - 1, w.d);
    var mine = Date.UTC(here.getFullYear(), here.getMonth(), here.getDate());
    return Math.round((there - mine) / 86400000);
  }

  // "tomorrow" / "yesterday" in the viewer's language; "" for today.
  function ltDayLabel(diff, locale) {
    if (!diff) return "";
    try {
      return new Intl.RelativeTimeFormat(locale || undefined, { numeric: "auto" }).format(diff, "day");
    } catch (_e) {
      return (diff > 0 ? "+" : "") + diff + "d";
    }
  }

  // The zone's lead over the viewer, "+7h" / "−5.5h"; "" when none.
  function ltDiffLabel(minutes, locale) {
    if (!minutes) return "";
    var hours = Math.round((minutes / 60) * 100) / 100;
    try {
      return new Intl.NumberFormat(locale || undefined, {
        style: "unit", unit: "hour", unitDisplay: "narrow", signDisplay: "exceptZero",
        maximumFractionDigits: 2
      }).format(hours);
    } catch (_e) {
      return (hours > 0 ? "+" : "") + hours + "h";
    }
  }

  // The time from `ms` to `toMs` (or since it, once past): {past, days,
  // daysLong "12 days", daysShort "12d", hm "04:03", sec ":12"}.
  function ltCountdown(ms, toMs, locale) {
    var diff = Math.floor(toMs / 1000) - Math.floor(ms / 1000);
    var past = diff < 0;
    var t = Math.abs(diff);
    var days = Math.floor(t / 86400);
    var h = Math.floor((t % 86400) / 3600);
    var mi = Math.floor((t % 3600) / 60);
    var s = t % 60;
    var pad = function (n) { return (n < 10 ? "0" : "") + n; };
    var unit = function (display) {
      try {
        return new Intl.NumberFormat(locale || undefined, { style: "unit", unit: "day", unitDisplay: display }).format(days);
      } catch (_e) {
        return days + (display === "long" ? " days" : "d");
      }
    };
    return {
      past: past,
      days: days,
      daysLong: days ? unit("long") : "",
      daysShort: days ? unit("narrow") : "",
      hm: pad(h) + ":" + pad(mi),
      sec: ":" + pad(s)
    };
  }

  // "5 minutes ago" / "in 2 hours" / "now", in the viewer's language.
  function ltRelative(ms, atMs, locale) {
    var d = Math.round((atMs - ms) / 1000);
    var a = Math.abs(d);
    var steps = [[60, "second", 1], [3600, "minute", 60], [86400, "hour", 3600],
      [2592000, "day", 86400], [31536000, "month", 2592000], [Infinity, "year", 31536000]];
    var unit = "second";
    var div = 1;
    for (var i = 0; i < steps.length; i++) {
      if (a < steps[i][0]) { unit = steps[i][1]; div = steps[i][2]; break; }
    }
    // Rounded by size, so 90 minutes is "2 hours" both ahead and ago.
    var v = unit === "second" && a < 45 ? 0 : (d < 0 ? -1 : 1) * Math.round(a / div);
    try {
      return new Intl.RelativeTimeFormat(locale || undefined, { numeric: "auto" }).format(v, unit);
    } catch (_e) {
      return v + " " + unit;
    }
  }

  // A fixed instant's date and time, "Fri, 24 December, 18:00".
  function ltDateTime(ms, zone, locale, hourCycle) {
    var fixed = zone && typeof zone.offset === "number";
    var at = new Date(fixed ? ms + zone.offset * 60000 : ms);
    var tz = fixed ? "UTC" : zone && zone.tz;
    var o = { weekday: "short", day: "numeric", month: "long", hour: "2-digit", minute: "2-digit" };
    if (tz) o.timeZone = tz;
    if (hourCycle === "24h") o.hourCycle = "h23";
    if (hourCycle === "12h") o.hourCycle = "h12";
    var f = ltFormatter(locale, o);
    return f.fmt ? f.fmt.format(at) : at.toISOString();
  }

  if (typeof module !== "undefined" && module.exports) {
    module.exports = {
    pkFitRow: pkFitRow,
    pkFitRowsFor: pkFitRowsFor,
      rectsOverlap: rectsOverlap,
      fitSpan: fitSpan,
      settle: settle,
      packUp: packUp,
      ltParts: ltParts,
      faceVars: faceVars,
      ltOffsetLabel: ltOffsetLabel,
      ltLocale: ltLocale,
      ltWall: ltWall,
      ltZoneOffset: ltZoneOffset,
      ltWallToMs: ltWallToMs,
      ltDayDiff: ltDayDiff,
      ltDayLabel: ltDayLabel,
      ltDiffLabel: ltDiffLabel,
      ltCountdown: ltCountdown,
      ltRelative: ltRelative,
      ltDateTime: ltDateTime
    };
  }

  window.PhoenixKitDashboardsHooks.DashboardFreeDrag = {
    mounted() {
      var self = this;
      this._onDown = function (e) {
        // Ignore a second finger/pointer while a drag is already in flight — a
        // concurrent start would overwrite the live listener refs and leak them.
        if (self.card) return;
        // Primary button only — a right-click must open the context menu, not
        // start a drag that never sees its pointerup.
        if (e.button != null && e.button !== 0) return;
        // The whole top bar is the handle, but its buttons (settings/remove/
        // restack) must stay buttons — a press on them never starts a drag.
        if (e.target.closest("button, a, input, select, textarea, label")) return;
        var handle = e.target.closest(".pk-free-handle");
        if (!handle || !self.el.contains(handle)) return;
        var card = handle.closest(".sortable-item");
        if (card) {
          e.preventDefault();
          self.startDrag(card, e);
        }
      };
      this.el.addEventListener("pointerdown", this._onDown);
    },

    destroyed() {
      if (this._onDown) this.el.removeEventListener("pointerdown", this._onDown);
      this.stopTracking();
    },

    startDrag(card, e) {
      var self = this;
      var rect = card.getBoundingClientRect();
      this.card = card;
      this.pointerId = e.pointerId;
      // Screen px per CSS px (the fit-scale transform on the canvas; 1 otherwise).
      this.zoomX = card.offsetWidth ? rect.width / card.offsetWidth : 1;
      this.zoomY = card.offsetHeight ? rect.height / card.offsetHeight : 1;
      // The card is absolutely positioned inside the canvas; offsetLeft/Top ARE
      // its fx/fy. Drag updates left/top directly — pixel-precise, never snapped.
      this.startLeft = card.offsetLeft;
      this.startTop = card.offsetTop;
      this.startClientX = e.clientX;
      this.startClientY = e.clientY;
      // Pane scroll compensation: edge auto-scroll (or a wheel) moves the canvas
      // under the stationary pointer, so the scroll delta is part of the drag
      // delta (in screen px, like the client coords).
      this.pane = document.getElementById("dashboard-free-fit");
      this.startScrollTop = this.pane ? this.pane.scrollTop : 0;
      this.startScrollLeft = this.pane ? this.pane.scrollLeft : 0;

      card.style.zIndex = "50";
      card.style.opacity = "0.85";
      card.style.transition = "none";

      this.edge = makeEdgeScroller(
        function () {
          return self.pane;
        },
        function (ev) {
          if (ev) self.applyMove(ev);
        }
      );

      this._onMove = function (ev) {
        if (ev.pointerId !== self.pointerId) return;
        // A mouse released OUTSIDE the window never delivers pointerup — the
        // next move arrives with no buttons pressed: treat it as a cancel.
        if (ev.pointerType === "mouse" && ev.buttons === 0) return self.cancelDrag();
        self.applyMove(ev);
        self.edge.update(ev);
      };
      this._onUp = function (ev) {
        if (ev.pointerId !== self.pointerId) return;
        self.endDrag(ev);
      };
      this._onCancel = function (ev) {
        if (ev.pointerId !== self.pointerId) return;
        self.cancelDrag();
      };
      document.addEventListener("pointermove", this._onMove);
      document.addEventListener("pointerup", this._onUp);
      document.addEventListener("pointercancel", this._onCancel);
    },

    // Scroll-compensated drag deltas → the card's new canvas-relative position.
    applyMove(ev) {
      var d = this.deltas(ev);
      this.card.style.left = Math.max(0, this.startLeft + d.dx) + "px";
      this.card.style.top = Math.max(0, this.startTop + d.dy) + "px";
    },

    deltas(ev) {
      var sx = this.pane ? this.pane.scrollLeft - this.startScrollLeft : 0;
      var sy = this.pane ? this.pane.scrollTop - this.startScrollTop : 0;
      return {
        dx: (ev.clientX - this.startClientX + sx) / this.zoomX,
        dy: (ev.clientY - this.startClientY + sy) / this.zoomY
      };
    },

    endDrag(e) {
      var card = this.card;
      var d = this.deltas(e);
      this.stopTracking();
      if (!card) return;

      var fx = Math.round(Math.max(0, this.startLeft + d.dx));
      var fy = Math.round(Math.max(0, this.startTop + d.dy));

      // Leave the card exactly where it was dropped (px). The server re-render
      // sets the same left/top, so nothing moves — no snap, no rubber-band.
      card.style.left = fx + "px";
      card.style.top = fy + "px";
      card.style.zIndex = "";
      card.style.opacity = "";
      card.style.transition = "";
      card.setAttribute("data-fx", fx);
      card.setAttribute("data-fy", fy);
      this.card = null;

      this.pushEvent("move_widget_to", { id: card.getAttribute("data-id"), fx: fx, fy: fy });
    },

    // Cancelled gesture: snap the card back to where it started + detach listeners.
    cancelDrag() {
      var card = this.card;
      this.stopTracking();
      if (!card) return;
      card.style.left = this.startLeft + "px";
      card.style.top = this.startTop + "px";
      card.style.zIndex = "";
      card.style.opacity = "";
      card.style.transition = "";
      this.card = null;
    },

    stopTracking() {
      if (this.edge) {
        this.edge.stop();
        this.edge = null;
      }
      if (this._onMove) document.removeEventListener("pointermove", this._onMove);
      if (this._onUp) document.removeEventListener("pointerup", this._onUp);
      if (this._onCancel) document.removeEventListener("pointercancel", this._onCancel);
      this._onMove = this._onUp = this._onCancel = null;
    },
  };

  // `DashboardResize` — per-card corner-drag resize (both grid + free modes).
  // During the drag the card is sized in raw pixels so it follows the cursor
  // freely; on release it snaps to the nearest whole cell and pushes the absolute
  // target span. The final placement is written client-side with the same values
  // the server will render, so the server re-render confirms it with no flicker.
  window.PhoenixKitDashboardsHooks.DashboardResize = {
    mounted() {
      var self = this;
      this._onDown = function (e) {
        // Ignore a concurrent pointer while a resize is already in flight (its
        // listener refs are live; a second start would overwrite and leak them).
        if (self._onMove) return;
        // Primary button only (same rationale as the drag hooks).
        if (e.button != null && e.button !== 0) return;
        var handle = e.target.closest(".pk-resize-handle");
        if (!handle || !self.el.contains(handle)) return;
        e.preventDefault();
        e.stopPropagation();
        self.startResize(e);
      };
      this.el.addEventListener("pointerdown", this._onDown);
    },

    destroyed() {
      if (this._onDown) this.el.removeEventListener("pointerdown", this._onDown);
      var mid = !!this._onMove;
      this.stopTracking();
      // Torn down mid-resize (the card removed): the neighbours it pushed go
      // back to their own cells (grok, 2026-12-01).
      if (mid) {
        (this.siblings || []).forEach(function (s) {
          s.el.setAttribute("style", s.style);
        });
      }
    },

    intVal(name, fallback) {
      var v = parseInt(this.el.getAttribute(name), 10);
      return isNaN(v) ? fallback : v;
    },

    maxRows() {
      var grid = document.getElementById("dashboard-grid");
      var v = grid && parseInt(grid.getAttribute("data-max-rows"), 10);
      return v || 36;
    },

    // CSS px for a span of `n` cells given per-cell stride + gap: n cells hold
    // (n-1) inner gaps → n*stride - gap.
    spanPx(n, stride, gap) {
      return n * stride - gap;
    },

    // The snapped cell size for a raw px request: nearest whole cells, clamped
    // to the widget's min/max and to the columns left from its own column —
    // never cut short by a neighbour (the neighbours make room: see
    // pushPreview). Mirrors the server's resize_widget/5.
    fitCells(wpx, hpx) {
      var room = isNaN(this.gridX) ? this.maxW : Math.max(this.cols - this.gridX, 1);
      var maxW = Math.min(this.maxW, room);
      var minW = Math.min(this.minW, room);
      var w = Math.max(minW, Math.min(maxW, Math.round((wpx + this.gapX) / this.strideX)));
      // Not past the board's bottom (it keeps its height while you resize).
      var room = isNaN(this.gridY) ? 160 : Math.max(this.maxRows() - this.gridY, 1);
      var maxH = Math.min(this.maxH, 160, room);
      var h = Math.max(Math.min(this.minH, maxH), Math.min(maxH, Math.round((hpx + this.gapY) / this.strideY)));
      return { w: w, h: h };
    },

    // Grid: the layout the server will store for this size — the card keeps
    // its cell, the others settle around it (the same `settle` as the drag).
    // Neighbours move live; the card's own final row is returned for the drop.
    pushPreview(w, h) {
      if (!this.siblings || isNaN(this.gridX) || isNaN(this.gridY)) return null;
      var id = this.el.getAttribute("data-id");
      var items = this.siblings.map(function (s) {
        return { id: s.id, x: s.x, y: s.y, w: s.w, h: s.h };
      });
      items.push({ id: id, x: this.gridX, y: this.gridY, w: w, h: h });
      var out = settle(items, this.cols, id);
      var mine = null;
      for (var i = 0; i < out.length; i++) {
        var p = out[i];
        if (p.id === id) {
          mine = p;
          continue;
        }
        var sib = this.siblingsById[p.id];
        sib.el.style.gridColumn = p.x + 1 + " / span " + p.w;
        sib.el.style.gridRow = p.y + 1 + " / span " + p.h;
      }
      return mine;
    },

    // Highlight the whole-cell rectangle the widget will snap to (grid resize), so
    // it's clear where a free-dragging corner will land. Anchored at the card's grid
    // cell (offsetLeft/Top, so it scales with the fit transform) and labelled W × H.
    snapPreview(wpx, hpx) {
      var fitted = this.fitCells(wpx, hpx);
      var w = fitted.w;
      var h = fitted.h;

      var el = this.preview;
      if (!el) {
        el = document.createElement("div");
        el.setAttribute("aria-hidden", "true");
        el.style.cssText =
          "position:absolute;pointer-events:none;z-index:45;box-sizing:border-box;" +
          "border:2px dashed var(--color-primary,#6366f1);border-radius:0.5rem;" +
          "background:color-mix(in srgb, var(--color-primary,#6366f1) 14%, transparent);" +
          "color:var(--color-primary,#6366f1);font-size:11px;font-weight:600;line-height:1;" +
          "display:flex;align-items:flex-start;justify-content:flex-end;padding:3px 5px;";
        (this.el.parentElement || document.body).appendChild(el);
        this.preview = el;
      }

      el.style.left = this.el.offsetLeft + "px";
      el.style.top = this.el.offsetTop + "px";
      el.style.width = this.spanPx(w, this.strideX, this.gapX) + "px";
      el.style.height = this.spanPx(h, this.strideY, this.gapY) + "px";
      el.textContent = w + " × " + h;
      this.pushPreview(w, h);
    },

    clearSnapPreview() {
      if (this.preview) {
        this.preview.remove();
        this.preview = null;
      }
    },

    startResize(e) {
      var self = this;
      var card = this.el;
      var rect = card.getBoundingClientRect();
      var parent = card.parentElement;
      var pst = parent ? getComputedStyle(parent) : {};

      this.free = card.getAttribute("data-free") === "true";
      // Screen px per CSS px, PER AXIS (the screenful fit may stretch the
      // axes slightly differently within its tolerance).
      this.zoomX = card.offsetWidth ? rect.width / card.offsetWidth : 1;
      this.zoomY = card.offsetHeight ? rect.height / card.offsetHeight : 1;
      this.pointerId = e.pointerId;
      this.startX = e.clientX;
      this.startY = e.clientY;
      this.startCssW = card.offsetWidth;
      this.startCssH = card.offsetHeight;
      // Clean, pre-mutation placement — restored verbatim on a cancelled gesture.
      this.origStyle = card.getAttribute("style") || "";

      if (this.free) {
        // Pixel canvas: size is free px within a sane range (the server clamps too).
        this.minPxW = this.minPxH = 60;
        this.maxPxW = this.maxPxH = 4000;
      } else {
        // Grid: snap targets are whole cells. Derive the exact per-cell stride
        // from the parent's gaps so the px<->cell conversion is accurate.
        this.startW = this.intVal("data-w", 4);
        this.startH = this.intVal("data-h", 2);
        this.minW = this.intVal("data-min-w", 1);
        this.maxW = this.intVal("data-max-w", 12);
        this.minH = this.intVal("data-min-h", 1);
        this.maxH = this.intVal("data-max-h", 8);
        // The lattice is gapless; the card's own margins play the "gap" role
        // in the span<->px formulas (box = n*stride - gap).
        var mst = getComputedStyle(card);
        this.gapX =
          (parseFloat(pst.columnGap) || 0) +
          (parseFloat(mst.marginLeft) || 0) +
          (parseFloat(mst.marginRight) || 0);
        this.gapY =
          (parseFloat(pst.rowGap) || 0) +
          (parseFloat(mst.marginTop) || 0) +
          (parseFloat(mst.marginBottom) || 0);
        this.strideX = this.startW ? (this.startCssW + this.gapX) / this.startW : this.startCssW || 1;
        this.strideY = this.startH ? (this.startCssH + this.gapY) / this.startH : this.startCssH || 1;
        this.minPxW = this.spanPx(this.minW, this.strideX, this.gapX);
        this.maxPxW = this.spanPx(this.maxW, this.strideX, this.gapX);
        this.minPxH = this.spanPx(this.minH, this.strideY, this.gapY);
        this.maxPxH = this.spanPx(this.maxH, this.strideY, this.gapY);
        // Explicit cell anchor + the other widgets' cells and styles: the
        // neighbours are pushed live (pushPreview) and restored on a cancel.
        this.gridX = parseInt(card.getAttribute("data-x"), 10);
        this.gridY = parseInt(card.getAttribute("data-y"), 10);
        this.cols = parent ? parseInt(parent.getAttribute("data-cols"), 10) || 12 : 12;
        this.siblings = [];
        this.siblingsById = {};
        if (parent && !isNaN(this.gridX) && !isNaN(this.gridY)) {
          var sibs = parent.querySelectorAll(".sortable-item[data-id]");
          for (var i = 0; i < sibs.length; i++) {
            if (sibs[i] === card) continue;
            var sib = {
              el: sibs[i],
              id: sibs[i].getAttribute("data-id"),
              style: sibs[i].getAttribute("style") || "",
              x: parseInt(sibs[i].getAttribute("data-x"), 10) || 0,
              y: parseInt(sibs[i].getAttribute("data-y"), 10) || 0,
              w: parseInt(sibs[i].getAttribute("data-w"), 10) || 1,
              h: parseInt(sibs[i].getAttribute("data-h"), 10) || 1
            };
            this.siblings.push(sib);
            this.siblingsById[sib.id] = sib;
          }
        }
      }

      card.style.zIndex = "40";
      card.style.transition = "none";
      card.classList.add("pk-resizing");

      this._onMove = function (ev) {
        if (ev.pointerId !== self.pointerId) return;
        // Mouse released outside the window: no pointerup arrives — cancel.
        if (ev.pointerType === "mouse" && ev.buttons === 0) return self.cancelResize();
        var dxCss = (ev.clientX - self.startX) / self.zoomX;
        var dyCss = (ev.clientY - self.startY) / self.zoomY;
        var wpx = Math.max(self.minPxW, Math.min(self.maxPxW, self.startCssW + dxCss));
        var hpx = Math.max(self.minPxH, Math.min(self.maxPxH, self.startCssH + dyCss));
        card.style.width = wpx + "px";
        card.style.height = hpx + "px";
        // Grid: light up the cells the widget will snap to on release.
        if (!self.free) self.snapPreview(wpx, hpx);
      };
      this._onUp = function (ev) {
        if (ev.pointerId !== self.pointerId) return;
        self.endResize(ev);
      };
      this._onCancel = function (ev) {
        if (ev.pointerId !== self.pointerId) return;
        self.cancelResize();
      };
      document.addEventListener("pointermove", this._onMove);
      document.addEventListener("pointerup", this._onUp);
      document.addEventListener("pointercancel", this._onCancel);
    },

    endResize(e) {
      var card = this.el;
      this.stopTracking();

      var dxCss = (e.clientX - this.startX) / this.zoomX;
      var dyCss = (e.clientY - this.startY) / this.zoomY;
      var pxW = Math.round(Math.max(this.minPxW, Math.min(this.maxPxW, this.startCssW + dxCss)));
      var pxH = Math.round(Math.max(this.minPxH, Math.min(this.maxPxH, this.startCssH + dyCss)));

      // The final placement is written via the CSSOM, never by rewriting the
      // attribute string: once any hook touches `el.style.*`, the browser
      // re-serializes the whole inline style (Chrome collapses the spans into a
      // `grid-area:` shorthand) and LiveView won't restore the server string while
      // its rendered value is unchanged — so a string match on `grid-column:` can
      // miss, silently reverting the card to its old span until the server ack (a
      // visible rubber-band). Clear the drag-only overrides, set the new geometry.
      card.style.zIndex = "";
      card.style.transition = "";
      card.classList.remove("pk-resizing");

      if (this.free) {
        // Free canvas: keep the exact px size (no snap); left/top are untouched
        // (a bottom-right resize grows from the fixed top-left).
        card.style.width = pxW + "px";
        card.style.height = pxH + "px";
        card.setAttribute("data-fw", pxW);
        card.setAttribute("data-fh", pxH);
        this.pushEvent("resize_widget_to", { id: card.getAttribute("data-id"), fw: pxW, fh: pxH });
        return;
      }

      // Grid: snap to the nearest whole cells and swap the drag's px size for
      // the snapped span; the layout settles exactly as the server will store
      // it (the card keeps its column; it may only rise into free rows).
      var fitted = this.fitCells(pxW, pxH);
      var w = fitted.w;
      var h = fitted.h;
      var mine = this.pushPreview(w, h);
      card.style.width = "";
      card.style.height = "";
      if (!isNaN(this.gridX) && !isNaN(this.gridY)) {
        card.style.gridColumn = this.gridX + 1 + " / span " + w;
        card.style.gridRow = (mine ? mine.y : this.gridY) + 1 + " / span " + h;
      } else {
        card.style.gridColumn = "span " + w;
        card.style.gridRow = "span " + h;
      }
      card.setAttribute("data-w", w);
      card.setAttribute("data-h", h);

      this.pushEvent("resize_widget_to", { id: card.getAttribute("data-id"), w: w, h: h });
    },

    // Cancelled gesture (e.g. touch interrupted): restore the pre-drag placement
    // and drop all listeners rather than leave the card stuck at a pixel size.
    cancelResize() {
      this.stopTracking();
      this.el.setAttribute("style", this.origStyle || "");
      this.el.classList.remove("pk-resizing");
      (this.siblings || []).forEach(function (s) {
        s.el.setAttribute("style", s.style);
      });
    },

    stopTracking() {
      this.clearSnapPreview();
      if (this._onMove) document.removeEventListener("pointermove", this._onMove);
      if (this._onUp) document.removeEventListener("pointerup", this._onUp);
      if (this._onCancel) document.removeEventListener("pointercancel", this._onCancel);
      this._onMove = this._onUp = this._onCancel = null;
    },
  };

  // `DashboardGridDrag` — explicit cell placement for GRID dashboards: grab a
  // widget by its `.pk-drag-handle` and drop it on any cell (gaps are fine —
  // that's the point of the grid type). A floating clone follows the cursor
  // while the widget itself jumps cell-to-cell under it as a live, cell-snapped
  // preview — but only through FREE cells (occupancy is checked against every
  // other widget's data-x/-y/-w/-h, which mirror the server's placements), so
  // the shown spot is always a legal one and the drop always matches the
  // preview. On drop it pushes `move_widget_grid` with the final cells; the
  // widget's style is already the server format, so the ack confirms with no
  // flicker. Cell math derives from the live grid metrics (data-cols +
  // computed gaps/auto-rows) and getBoundingClientRect, so it's correct under
  // the fit `transform: scale`.
  window.PhoenixKitDashboardsHooks.DashboardGridDrag = {
    mounted() {
      var self = this;
      // The LV pushes `sortable:flash` after a (legacy) reorder attempt (the
      // same contract core's SortableGrid uses — that hook isn't mounted here,
      // so this one answers it): pulse the moved card green/red.
      this.handleEvent("sortable:flash", function (payload) {
        if (!payload || !payload.uuid) return;
        var card = self.el.querySelector('.sortable-item[data-id="' + payload.uuid + '"]');
        if (!card || typeof card.animate !== "function") return;
        var color =
          payload.status === "ok"
            ? "rgba(34, 197, 94, 0.35)"
            : payload.status === "error"
              ? "rgba(239, 68, 68, 0.35)"
              : null;
        if (!color) return;
        card.animate(
          { backgroundColor: ["rgba(0, 0, 0, 0)", color, "rgba(0, 0, 0, 0)"] },
          { duration: 1100, easing: "ease-out" }
        );
      });
      this._onDown = function (e) {
        if (self.item) return;
        if (e.button != null && e.button !== 0) return;
        // The whole top bar is the handle, but its buttons (settings/remove)
        // must stay buttons — a press on them never starts a drag.
        if (e.target.closest("button, a, input, select, textarea, label")) return;
        var handle = e.target.closest(".pk-drag-handle");
        if (!handle) return;
        var item = handle.closest(".sortable-item[data-id]");
        if (!item || !self.el.contains(item)) return;
        e.preventDefault();
        self.startDrag(e, item);
      };
      this.el.addEventListener("pointerdown", this._onDown);
    },

    destroyed() {
      if (this._onDown) this.el.removeEventListener("pointerdown", this._onDown);
      var mid = !!this.item;
      this.finish();
      if (mid) this.restore();
    },

    intVal(el, name, fallback) {
      var v = parseInt(el.getAttribute(name), 10);
      return isNaN(v) ? fallback : v;
    },

    // Per-cell stride from the live grid: columns divide the board's width,
    // rows are a real `data-row-px` (the board grows downward rather than
    // shrinking). The scale terms stay for a host that transforms the page.
    metrics() {
      var cols = this.intVal(this.el, "data-cols", 64);
      var rows = this.intVal(this.el, "data-max-rows", 36);
      var rowPx = this.intVal(this.el, "data-row-px", 0);
      var rect = this.el.getBoundingClientRect();
      return {
        cols: cols,
        maxRows: rows,
        strideX: this.el.offsetWidth / cols,
        strideY: rowPx || this.el.offsetHeight / rows,
        scaleX: this.el.offsetWidth ? rect.width / this.el.offsetWidth : 1,
        scaleY: this.el.offsetHeight ? rect.height / this.el.offsetHeight : 1
      };
    },

    // A phone-width board is one column in reading order (CSS): cells mean
    // nothing there, so nothing is dragged.
    singleColumn() {
      var t = getComputedStyle(this.el).gridTemplateColumns || "";
      return t.trim().split(/\s+/).length <= 1;
    },

    startDrag(e, item) {
      var self = this;
      // A 0-size grid (hidden pane, pre-layout) would divide into NaN cells —
      // refuse the drag instead of pushing nonsense placements.
      if (!this.el.offsetWidth || !this.el.offsetHeight) return;
      if (this.singleColumn()) return;
      this.item = item;
      this.id = item.getAttribute("data-id");
      this.pointerId = e.pointerId;
      this.m = this.metrics();
      this.w = this.intVal(item, "data-w", 4);
      this.h = this.intVal(item, "data-h", 2);
      this.origin = { x: this.intVal(item, "data-x", 0), y: this.intVal(item, "data-y", 0) };
      this.target = { x: this.origin.x, y: this.origin.y };
      // Per gesture: a press-and-release with no move must never push the
      // previous drag's verdict (grok, 2026-12-01).
      this.changed = false;
      this.previewed = false;

      // Every widget's cell and style (the server renders data-x/-y on all):
      // the preview re-settles them all on each cell change, and a cancel
      // puts every style back.
      this.cards = [];
      this.cardsById = {};
      var sibs = this.el.querySelectorAll(".sortable-item[data-id]");
      for (var i = 0; i < sibs.length; i++) {
        var c = {
          el: sibs[i],
          id: sibs[i].getAttribute("data-id"),
          style: sibs[i].getAttribute("style") || "",
          x: this.intVal(sibs[i], "data-x", 0),
          y: this.intVal(sibs[i], "data-y", 0),
          w: this.intVal(sibs[i], "data-w", 1),
          h: this.intVal(sibs[i], "data-h", 1)
        };
        this.cards.push(c);
        this.cardsById[c.id] = c;
      }

      var rect = item.getBoundingClientRect();
      this.grabDX = e.clientX - rect.left;
      this.grabDY = e.clientY - rect.top;

      // Floating drag image: a copy sized to the on-screen (possibly fit-scaled)
      // widget, following the cursor — immediate, obvious "picked up" feedback.
      var clone = item.cloneNode(true);
      clone.removeAttribute("id");
      clone.removeAttribute("phx-hook");
      clone.classList.remove("sortable-item");
      clone.style.cssText =
        "position:fixed;margin:0;box-sizing:border-box;pointer-events:none;z-index:9999;left:" +
        rect.left +
        "px;top:" +
        rect.top +
        "px;width:" +
        rect.width +
        "px;height:" +
        rect.height +
        "px;opacity:.92;box-shadow:0 14px 34px rgba(0,0,0,.28);border-radius:.5rem;" +
        "transform:none;transition:none;cursor:grabbing;";
      document.body.appendChild(clone);
      this.clone = clone;

      // The clone is a static snapshot, but the original stays LiveView-managed
      // and keeps updating mid-drag (a clock ticks every second) — mirror those
      // updates into the clone so the copy in your hand doesn't visibly freeze
      // at grab-time while the drop placeholder ticks on.
      if (typeof MutationObserver === "function") {
        this._mirror = new MutationObserver(function () {
          if (self.clone && self.item) self.clone.innerHTML = self.item.innerHTML;
        });
        this._mirror.observe(item, {
          childList: true,
          subtree: true,
          characterData: true,
          attributes: true
        });
      }

      // The widget itself is the live drop preview — dimmed + dashed while it
      // tracks the drag cell-by-cell.
      item.style.opacity = "0.35";
      item.style.outline = "2px dashed var(--color-primary,#6366f1)";
      item.style.outlineOffset = "-2px";
      item.style.borderRadius = ".5rem";
      item.style.transition = "none";

      document.body.style.userSelect = "none";
      document.body.style.cursor = "grabbing";
      try {
        this.el.setPointerCapture(e.pointerId);
      } catch (_e) {}

      this.edge = makeEdgeScroller(
        function () {
          return document.getElementById("dashboard-grid-fit");
        },
        function () {
          self.track();
        }
      );

      this._onMove = function (ev) {
        if (ev.pointerId !== self.pointerId) return;
        // Mouse released outside the window: no pointerup arrives — cancel.
        if (ev.pointerType === "mouse" && ev.buttons === 0) return self.cancel();
        ev.preventDefault();
        self.clone.style.left = ev.clientX - self.grabDX + "px";
        self.clone.style.top = ev.clientY - self.grabDY + "px";
        self.track();
        self.edge.update(ev);
      };
      this._onUp = function (ev) {
        if (ev.pointerId === self.pointerId) self.drop();
      };
      this._onCancel = function (ev) {
        if (ev.pointerId === self.pointerId) self.cancel();
      };
      document.addEventListener("pointermove", this._onMove, { passive: false });
      document.addEventListener("pointerup", this._onUp);
      document.addEventListener("pointercancel", this._onCancel);
    },

    // The cell under the CLONE's top-left corner (the box the user is
    // placing), in grid coordinates. ANY cell is a target: the dragged widget
    // is pinned there and the rest settle around it (`settle`, the same steps
    // as the server's Grid.settle/3) — the other widgets move live, so the
    // preview is exactly the layout a drop stores. Nothing is ever refused.
    track() {
      var gridRect = this.el.getBoundingClientRect();
      var cloneRect = this.clone.getBoundingClientRect();
      var cssLeft = (cloneRect.left - gridRect.left) / this.m.scaleX;
      var cssTop = (cloneRect.top - gridRect.top) / this.m.scaleY;

      var tx = Math.round(cssLeft / this.m.strideX);
      var ty = Math.round(cssTop / this.m.strideY);
      tx = Math.max(0, Math.min(this.m.cols - this.w, tx));
      // Inside the board: it keeps its height while you drag (the size's
      // rows, or lower if a widget already is).
      ty = Math.max(0, Math.min(Math.max(this.m.maxRows, this.h) - this.h, ty));

      if (tx === this.target.x && ty === this.target.y && this.previewed) return;
      this.target = { x: tx, y: ty };
      this.previewed = true;

      var id = this.id;
      var items = this.cards.map(function (c) {
        return c.id === id
          ? { id: c.id, x: tx, y: ty, w: c.w, h: c.h }
          : { id: c.id, x: c.x, y: c.y, w: c.w, h: c.h };
      });
      var out = settle(items, this.m.cols, id);
      var changed = false;
      for (var i = 0; i < out.length; i++) {
        var p = out[i];
        var c = this.cardsById[p.id];
        if (p.x !== c.x || p.y !== c.y) changed = true;
        c.el.style.gridColumn = p.x + 1 + " / span " + p.w;
        c.el.style.gridRow = p.y + 1 + " / span " + p.h;
      }
      this.changed = changed;
    },

    drop() {
      var item = this.item;
      var target = this.target;
      var changed = this.changed;
      this.finish();
      if (!item || !changed) {
        if (item) this.restore();
        return;
      }
      this.pushEvent("move_widget_grid", { id: this.id, x: target.x, y: target.y });
    },

    // Every card back to its pre-drag style (a cancelled or empty gesture).
    restore() {
      (this.cards || []).forEach(function (c) {
        c.el.setAttribute("style", c.style);
      });
    },

    // Cancelled gesture: back to the pre-drag placement.
    cancel() {
      this.finish();
      this.restore();
    },

    finish() {
      if (this.edge) {
        this.edge.stop();
        this.edge = null;
      }
      if (this._mirror) {
        this._mirror.disconnect();
        this._mirror = null;
      }
      if (this.clone) {
        this.clone.remove();
        this.clone = null;
      }
      this.previewed = false;
      if (this.item) {
        // Keep the (possibly moved) grid placement; drop only the drag styling.
        this.item.style.opacity = "";
        this.item.style.outline = "";
        this.item.style.outlineOffset = "";
        this.item.style.borderRadius = "";
        this.item.style.transition = "";
        try {
          this.el.releasePointerCapture(this.pointerId);
        } catch (_e) {}
        this.item = null;
      }
      document.body.style.userSelect = "";
      document.body.style.cursor = "";
      if (this._onMove) document.removeEventListener("pointermove", this._onMove);
      if (this._onUp) document.removeEventListener("pointerup", this._onUp);
      if (this._onCancel) document.removeEventListener("pointercancel", this._onCancel);
      this._onMove = this._onUp = this._onCancel = null;
    }
  };


  // `DashboardCatalogDrag` — drag a widget TYPE out of the catalog and drop it
  // where it should go: on a grid cell (cell-snapped dashed preview, free cells
  // only — mirrors DashboardGridDrag) or on the pixel canvas (exact px). A drag
  // arms on pointerdown but only starts after ~6px of travel, so a plain CLICK
  // still adds at the first free spot via the entry's phx-click (a completed
  // drag swallows that click). Drop pushes `add_widget_at` (grid, 0-based cells)
  // or `add_widget_px` (canvas px); dropping anywhere else cancels.
  window.PhoenixKitDashboardsHooks.DashboardCatalogDrag = {
    mounted() {
      var self = this;
      this._onDown = function (e) {
        if (self.active) return;
        if (e.button != null && e.button !== 0) return;
        var entry = e.target.closest("[data-widget-key]");
        if (!entry || !self.el.contains(entry)) return;
        self.arm(e, entry);
      };
      // Capture-phase: a pointerup that ends a real drag is followed by a click
      // on the entry (when the pointer never left it) — swallow it so the drop
      // doesn't ALSO add a first-free-cell copy. Time-windowed, NOT a latched
      // flag: a drag that ends away from the catalog produces no trailing click,
      // and a latched flag would eat the user's NEXT legitimate click instead.
      this._onClick = function (e) {
        if (self.suppressUntil && performance.now() < self.suppressUntil) {
          self.suppressUntil = 0;
          e.preventDefault();
          e.stopPropagation();
        }
      };
      this.el.addEventListener("pointerdown", this._onDown);
      this.el.addEventListener("click", this._onClick, true);
    },

    destroyed() {
      if (this._onDown) this.el.removeEventListener("pointerdown", this._onDown);
      if (this._onClick) this.el.removeEventListener("click", this._onClick, true);
      var mid = this.dragging;
      this.cleanup();
      if (mid) this.restoreCards();
    },

    arm(e, entry) {
      var self = this;
      this.active = true;
      this.dragging = false;
      this.entry = entry;
      this.pointerId = e.pointerId;
      this.startX = e.clientX;
      this.startY = e.clientY;
      this._onMove = function (ev) {
        if (ev.pointerId !== self.pointerId) return;
        // Mouse released outside the window: no pointerup arrives — cancel.
        if (ev.pointerType === "mouse" && ev.buttons === 0) return self.cancel();
        self.move(ev);
      };
      this._onUp = function (ev) {
        if (ev.pointerId === self.pointerId) self.drop();
      };
      this._onCancel = function (ev) {
        if (ev.pointerId === self.pointerId) self.cancel();
      };
      document.addEventListener("pointermove", this._onMove, { passive: false });
      document.addEventListener("pointerup", this._onUp);
      document.addEventListener("pointercancel", this._onCancel);
    },

    move(ev) {
      if (!this.dragging) {
        var dx = ev.clientX - this.startX;
        var dy = ev.clientY - this.startY;
        if (dx * dx + dy * dy < 36) return;
        this.begin();
      }
      ev.preventDefault();
      this.ghost.style.left = ev.clientX + 10 + "px";
      this.ghost.style.top = ev.clientY + 10 + "px";

      // The panel overlays the grid's right edge, so once the drag LEAVES the
      // panel it closes (stays closed for the rest of the drag) — every cell,
      // including those under it, becomes a drop target. cleanup() restores it
      // after the drop, so the catalog is right back for the next widget.
      if (!this.panelHidden) {
        var pr = this.el.getBoundingClientRect();

        if (
          ev.clientX < pr.left ||
          ev.clientX > pr.right ||
          ev.clientY < pr.top ||
          ev.clientY > pr.bottom
        ) {
          this.panelHidden = true;
          this.el.style.visibility = "hidden";
        }
      }

      this.track(ev);
      if (this.edge) this.edge.update(ev);
    },

    begin() {
      this.dragging = true;
      this.key = this.entry.getAttribute("data-widget-key");
      this.defW = parseInt(this.entry.getAttribute("data-w"), 10) || 4;
      this.defH = parseInt(this.entry.getAttribute("data-h"), 10) || 2;
      this.target = null;
      this.grid = document.getElementById("dashboard-grid");
      this.canvas = document.getElementById("dashboard-free-grid");
      this.pane = document.getElementById(this.grid ? "dashboard-grid-fit" : "dashboard-free-fit");

      if (this.grid && (!this.grid.offsetWidth || !this.grid.offsetHeight)) {
        // A 0-size grid (hidden pane, pre-layout) would divide into NaN cells.
        this.grid = null;
      }

      if (this.grid) {
        var cols = parseInt(this.grid.getAttribute("data-cols"), 10) || 64;
        var rows = parseInt(this.grid.getAttribute("data-max-rows"), 10) || 36;
        var rowPx = parseInt(this.grid.getAttribute("data-row-px"), 10) || 0;
        var rect0 = this.grid.getBoundingClientRect();
        this.m = {
          cols: cols,
          maxRows: rows,
          strideX: this.grid.offsetWidth / cols,
          strideY: rowPx || this.grid.offsetHeight / rows,
          scaleX: this.grid.offsetWidth ? rect0.width / this.grid.offsetWidth : 1,
          scaleY: this.grid.offsetHeight ? rect0.height / this.grid.offsetHeight : 1
        };
        this.w = Math.min(this.defW, cols);
        // Clamp height like the server does — the preview must match the drop.
        this.h = Math.min(this.defH, 160);
        // The placed widgets and their styles: they make room live while the
        // new one is held over the board, and go back when it leaves.
        this.cards = [];
        var sibs = this.grid.querySelectorAll(".sortable-item[data-id]");
        for (var i = 0; i < sibs.length; i++) {
          this.cards.push({
            el: sibs[i],
            id: sibs[i].getAttribute("data-id"),
            style: sibs[i].getAttribute("style") || "",
            x: parseInt(sibs[i].getAttribute("data-x"), 10) || 0,
            y: parseInt(sibs[i].getAttribute("data-y"), 10) || 0,
            w: parseInt(sibs[i].getAttribute("data-w"), 10) || 1,
            h: parseInt(sibs[i].getAttribute("data-h"), 10) || 1
          });
        }
      }

      this.panelHidden = false;

      var self = this;

      this.edge = makeEdgeScroller(
        function () {
          return self.pane;
        },
        function (ev) {
          if (ev) self.track(ev);
        }
      );

      // Floating ghost: a copy of the catalog row following the cursor.
      var r = this.entry.getBoundingClientRect();
      var ghost = this.entry.cloneNode(true);
      ghost.removeAttribute("id");
      ghost.style.cssText =
        "position:fixed;pointer-events:none;z-index:9999;margin:0;width:" +
        r.width +
        "px;left:" +
        r.left +
        "px;top:" +
        r.top +
        "px;opacity:.92;background:var(--color-base-100);box-shadow:0 14px 34px rgba(0,0,0,.28);" +
        "border-radius:.5rem;cursor:grabbing;";
      document.body.appendChild(ghost);
      this.ghost = ghost;

      document.body.style.userSelect = "none";
      document.body.style.cursor = "grabbing";
    },

    // The would-be placement under the pointer. Any cell of the board is a
    // target: the new widget is pinned there and the placed ones settle
    // around it (`settle`, as the server's add_widget_at does), shown live
    // with a dashed footprint where it will land. Outside the board, or back
    // over the catalog, there is no target and everything goes back.
    track(ev) {
      // Whether the pointer is over the (still-visible) catalog panel. Use rect
      // math, NOT ev.target.closest(): on touch the pointerdown target keeps
      // implicit pointer capture for the whole gesture, so ev.target stays the
      // catalog entry and closest() would report "over catalog" forever —
      // cancelling every drop. Mirrors the panel-hide rect check above. Once the
      // panel hides (pointer left it), cells under it are droppable → false.
      var overCatalog = false;
      if (!this.panelHidden) {
        var cr = this.el.getBoundingClientRect();
        overCatalog =
          ev.clientX >= cr.left &&
          ev.clientX <= cr.right &&
          ev.clientY >= cr.top &&
          ev.clientY <= cr.bottom;
      }
      // Grid mode targets the (possibly letterboxed) ARTBOARD, not the whole
      // pane — a drop in the blank letterbox margins must cancel, not clamp
      // onto the board. Pixel mode keeps the pane (its canvas fills it).
      var surface = this.grid || this.pane;
      var pane = surface ? surface.getBoundingClientRect() : null;
      var over =
        pane &&
        !overCatalog &&
        ev.clientX >= pane.left &&
        ev.clientX <= pane.right &&
        ev.clientY >= pane.top &&
        ev.clientY <= pane.bottom;

      if (!over) {
        this.target = null;
        this.hidePreview();
        return;
      }

      if (this.grid) {
        var rect = this.grid.getBoundingClientRect();
        var tx = Math.floor((ev.clientX - rect.left) / this.m.scaleX / this.m.strideX);
        var ty = Math.floor((ev.clientY - rect.top) / this.m.scaleY / this.m.strideY);
        tx = Math.max(0, Math.min(this.m.cols - this.w, tx));
        ty = Math.max(0, Math.min(Math.max(this.m.maxRows, this.h) - this.h, ty));
        if (!this.target || this.target.x !== tx || this.target.y !== ty) {
          this.target = { x: tx, y: ty };
          var items = this.cards.map(function (c) {
            return { id: c.id, x: c.x, y: c.y, w: c.w, h: c.h };
          });
          items.push({ id: "\u0000new", x: tx, y: ty, w: this.w, h: this.h });
          var out = settle(items, this.m.cols, "\u0000new");
          var mine = out[out.length - 1];
          for (var i = 0; i < this.cards.length; i++) {
            this.cards[i].el.style.gridColumn = out[i].x + 1 + " / span " + out[i].w;
            this.cards[i].el.style.gridRow = out[i].y + 1 + " / span " + out[i].h;
          }
          this.showGridPreview(mine.x, mine.y);
        }
      } else if (this.canvas) {
        var crect = this.canvas.getBoundingClientRect();
        var scale = this.canvas.offsetWidth ? crect.width / this.canvas.offsetWidth : 1;
        var fx = Math.max(0, Math.round((ev.clientX - crect.left) / scale));
        var fy = Math.max(0, Math.round((ev.clientY - crect.top) / scale));
        this.target = { fx: fx, fy: fy };
        this.showCanvasPreview(fx, fy);
      }
    },

    previewEl(parent) {
      if (!this.preview) {
        var el = document.createElement("div");
        el.setAttribute("aria-hidden", "true");
        el.style.cssText =
          "pointer-events:none;box-sizing:border-box;z-index:45;" +
          "border:2px dashed var(--color-primary,#6366f1);border-radius:0.5rem;" +
          "background:color-mix(in srgb, var(--color-primary,#6366f1) 14%, transparent);";
        parent.appendChild(el);
        this.preview = el;
      }
      this.preview.style.display = "";
      return this.preview;
    },

    showGridPreview(x, y) {
      var el = this.previewEl(this.grid);
      el.style.position = "";
      el.style.gridColumn = x + 1 + " / span " + this.w;
      el.style.gridRow = y + 1 + " / span " + this.h;
    },

    showCanvasPreview(fx, fy) {
      var el = this.previewEl(this.canvas);
      el.style.position = "absolute";
      el.style.left = fx + "px";
      el.style.top = fy + "px";
      el.style.width = this.defW * 25 + "px";
      el.style.height = this.defH * 25 + "px";
    },

    hidePreview() {
      if (this.preview) this.preview.style.display = "none";
      this.restoreCards();
    },

    restoreCards() {
      (this.cards || []).forEach(function (c) {
        c.el.setAttribute("style", c.style);
      });
    },

    drop() {
      var wasDragging = this.dragging;
      var target = this.target;
      var key = this.key;
      var grid = !!this.grid;
      this.cleanup();
      if (!wasDragging) return;
      this.suppressUntil = performance.now() + 350;
      if (!target) return;
      if (grid) {
        this.pushEvent("add_widget_at", { key: key, x: target.x, y: target.y });
      } else {
        this.pushEvent("add_widget_px", { key: key, fx: target.fx, fy: target.fy });
      }
    },

    cancel() {
      if (this.dragging) this.suppressUntil = performance.now() + 350;
      this.cleanup();
      this.restoreCards();
    },

    cleanup() {
      if (this.edge) {
        this.edge.stop();
        this.edge = null;
      }
      this.el.style.visibility = "";
      if (this.ghost) {
        this.ghost.remove();
        this.ghost = null;
      }
      if (this.preview) {
        this.preview.remove();
        this.preview = null;
      }
      document.body.style.userSelect = "";
      document.body.style.cursor = "";
      if (this._onMove) document.removeEventListener("pointermove", this._onMove);
      if (this._onUp) document.removeEventListener("pointerup", this._onUp);
      if (this._onCancel) document.removeEventListener("pointercancel", this._onCancel);
      this._onMove = this._onUp = this._onCancel = null;
      this.active = false;
      this.dragging = false;
      this.target = null;
      this.entry = null;
      this.grid = null;
      this.canvas = null;
      this.pane = null;
    }
  };

  // `DashboardFreeFit` — scales the free canvas to FILL the available width
  // (fit-to-width). Vertical overflow scrolls. Uses `transform: scale` (not
  // CSS `zoom`) so the drag/resize
  // hooks' `rect.width / offsetWidth` still reads the exact scale. A `.pk-free-spacer`
  // sized to the scaled canvas gives the scroll area its extent.
  window.PhoenixKitDashboardsHooks.DashboardFreeFit = {
    mounted() {
      var self = this;
      // A ResizeObserver re-fits whenever the container's width changes — viewport,
      // sidebar, or catalog toggle (a flex reflow). `scrollbar-gutter: stable` on
      // the container keeps its width stable, so fit()'s child changes can't feed
      // back into a resize loop. A window `resize` listener is a belt-and-suspenders
      // fallback; `updated()` covers logical-dim changes from widget moves.
      if (typeof ResizeObserver === "function") {
        this._ro = new ResizeObserver(function () {
          self.fit();
        });
        this._ro.observe(this.el);
      }
      this._onResize = function () {
        self.fit();
      };
      window.addEventListener("resize", this._onResize);
      this.fit();
    },

    updated() {
      this.fit();
    },

    destroyed() {
      if (this._ro) this._ro.disconnect();
      window.removeEventListener("resize", this._onResize);
    },

    fit() {
      var canvas = this.el.querySelector(".pk-free-canvas");
      var spacer = this.el.querySelector(".pk-free-spacer");
      if (!canvas || !spacer) return;

      var contentW = parseFloat(canvas.getAttribute("data-logical-width")) || canvas.offsetWidth;
      var logicalH = parseFloat(canvas.getAttribute("data-logical-height")) || canvas.offsetHeight;
      if (!contentW || !logicalH) return;

      var cs = getComputedStyle(this.el);
      var pad = (parseFloat(cs.paddingLeft) || 0) + (parseFloat(cs.paddingRight) || 0);
      var avail = this.el.clientWidth - pad;
      if (avail <= 0) return;

      // The canvas is at least as wide as the container, so an empty / narrow
      // layout sits at natural size (scale 1) instead of pre-shrunk; only a layout
      // that extends past the container width scales down to fit.
      var designW = Math.max(contentW, avail);
      canvas.style.width = designW + "px";

      var scale = avail / designW;

      // …and at least as TALL as the container, so the canvas fills the pane
      // edge-to-edge (no visible gap below short content); taller content
      // scrolls as before.
      var padY =
        (parseFloat(cs.paddingTop) || 0) + (parseFloat(cs.paddingBottom) || 0);
      var availH = this.el.clientHeight - padY;
      var designH = Math.max(logicalH, availH / scale);
      canvas.style.height = designH + "px";

      canvas.style.transformOrigin = "top left";
      canvas.style.transform = "scale(" + scale + ")";
      // The scaled canvas is position:absolute (out of flow); the spacer carries
      // the scaled dimensions so the container scrolls to fit it.
      spacer.style.width = designW * scale + "px";
      spacer.style.height = designH * scale + "px";
      // Reveal only once scaled, so the pre-fit (unscaled) frame never
      // flashes — and cancel the no-JS fallback reveal animation.
      canvas.style.opacity = "1";
      canvas.style.animation = "none";
    },
  };

  // `DashboardGridFit` — a grid board fills its pane's width (CSS) with
  // 25px rows; on a window taller than a screenful the rows GROW (never
  // shrink) so the board fills the height too, up to 45px (Max,
  // 2026-12-22: on a tall monitor a third of the page stayed empty under
  // a one-screen board). A screenful is the size's `rows` (or the widgets'
  // extent, if lower): `data-fit-rows`, or for the automatic board
  // `data-fit-sizes` = "min_width:rows,…", the size in force picked by the
  // board's width exactly as the CSS picks it. Sets `--pk-row` on the pane;
  // without JavaScript the rows stay 25px.
  // 25px is the lattice; 45px (1.8×) keeps a widget's shape sane on a
  // portrait or very tall screen. Literals, not vars: the tests call this
  // through `module.exports` before the bundle's later lines have run.
  function pkFitRow(avail, rows) {
    if (!(rows > 0) || !(avail > 0)) return 25;
    return Math.max(25, Math.min(45, Math.floor(avail / rows)));
  }

  function pkFitRowsFor(sizesAttr, boardWidth) {
    var best = null;
    String(sizesAttr || "").split(",").forEach(function (pair, i) {
      var parts = pair.split(":");
      var min = parseInt(parts[0], 10) || 0;
      var rows = parseInt(parts[1], 10) || 0;
      if (i === 0 || boardWidth >= min) best = rows;
    });
    return best;
  }

  window.PhoenixKitDashboardsHooks.DashboardGridFit = {
    mounted() {
      var self = this;
      this._fit = function () { self.fit(); };
      if (window.ResizeObserver) {
        this._ro = new ResizeObserver(this._fit);
        this._ro.observe(this.el);
      }
      window.addEventListener("resize", this._fit);
      this.fit();
    },
    updated() { this.fit(); },
    destroyed() {
      if (this._ro) this._ro.disconnect();
      window.removeEventListener("resize", this._fit);
    },
    fit() {
      var el = this.el;
      var grid = el.querySelector(".pk-grid");
      var board = el.querySelector(".pk-board");
      var rows = el.hasAttribute("data-fit-sizes")
        ? pkFitRowsFor(el.getAttribute("data-fit-sizes"), board ? board.offsetWidth : 0)
        : parseInt(el.getAttribute("data-fit-rows"), 10);
      if (!grid || !rows) {
        el.style.removeProperty("--pk-row");
        return;
      }
      // From the grid's top (in the scrolled page or pane) to the window's
      // bottom, less the pane's own bottom padding and a small margin.
      var top = grid.getBoundingClientRect().top + el.scrollTop;
      var pad = parseFloat(getComputedStyle(el).paddingBottom) || 0;
      var px = pkFitRow(window.innerHeight - top - pad - 12, rows);
      el.style.setProperty("--pk-row", px + "px");
      grid.setAttribute("data-row-px", String(px));
    }
  };

  // `DashboardFitScreen` — the Layout bar's "Fit screen" button: report the
  // REAL screen pixels (not the pane — the layout should match the display,
  // which is what fullscreen/kiosk rendering gets) so the server can size the
  // layout's lattice to this screen.
  window.PhoenixKitDashboardsHooks.DashboardFitScreen = {
    mounted() {
      var self = this;
      this._onClick = function () {
        self.pushEvent("fit_screen", {
          w: window.screen && window.screen.width ? window.screen.width : window.innerWidth,
          h: window.screen && window.screen.height ? window.screen.height : window.innerHeight
        });
      };
      this.el.addEventListener("click", this._onClick);
    },
    destroyed() {
      this.el.removeEventListener("click", this._onClick);
    }
  };

  // `DashboardFullscreen` — a button that toggles native fullscreen on its
  // `data-target` element (the grid fit container), so the current view fills a TV
  // (or a phone in landscape). A fullscreenchange nudges a resize so DashboardGridFit
  // re-fits (fills) at the new size. Must run in the click gesture (browser rule).
  window.PhoenixKitDashboardsHooks.DashboardFullscreen = {
    mounted() {
      var self = this;
      this._onClick = function () {
        var target = document.getElementById(self.el.getAttribute("data-target"));
        if (document.fullscreenElement) {
          document.exitFullscreen();
        } else if (target && target.requestFullscreen) {
          target.requestFullscreen().catch(function () {});
        }
      };
      this.el.addEventListener("click", this._onClick);

      // Idle-cursor (YouTube-style): in fullscreen the pointer auto-hides after
      // a spell of no movement and reappears the instant it moves — a wall TV
      // shouldn't show a stray arrow. Driven by the `pk-cursor-idle` class
      // (CSS forces `cursor: none` on the fullscreen subtree while set).
      this._idleTimer = null;
      this._fsEl = null;

      this._bump = function () {
        if (!self._fsEl) return;
        self._fsEl.classList.remove("pk-cursor-idle");
        if (self._idleTimer) clearTimeout(self._idleTimer);
        self._idleTimer = setTimeout(function () {
          if (self._fsEl && document.fullscreenElement) self._fsEl.classList.add("pk-cursor-idle");
        }, 2500);
      };

      this._stopIdle = function () {
        if (self._idleTimer) {
          clearTimeout(self._idleTimer);
          self._idleTimer = null;
        }
        if (self._fsEl) {
          self._fsEl.classList.remove("pk-cursor-idle");
          self._fsEl.removeEventListener("mousemove", self._bump);
          self._fsEl = null;
        }
      };

      this._onFsChange = function () {
        window.dispatchEvent(new Event("resize"));

        if (document.fullscreenElement) {
          self._fsEl = document.fullscreenElement;
          self._fsEl.addEventListener("mousemove", self._bump);
          self._bump();
        } else {
          self._stopIdle();
        }
      };
      document.addEventListener("fullscreenchange", this._onFsChange);
    },

    destroyed() {
      if (this._onClick) this.el.removeEventListener("click", this._onClick);
      if (this._onFsChange) document.removeEventListener("fullscreenchange", this._onFsChange);
      if (this._stopIdle) this._stopIdle();
    },
  };

  // `DashboardVisibility` — pause the server's live-widget refresh loop while
  // this tab is hidden, resume (snap-to-now) when it returns. The refresh loop
  // runs server-side and isn't throttled, so without this a backgrounded tab
  // accumulates a clock update every second; on refocus the whole backlog
  // replays in a visible burst ("fast-forward"). visibilitychange fires before
  // the browser throttles, so the pause reliably lands.
  window.PhoenixKitDashboardsHooks.DashboardVisibility = {
    mounted() {
      var self = this;
      this._onVis = function () {
        self.pushEvent(document.hidden ? "refresh_pause" : "refresh_resume", {});
      };
      document.addEventListener("visibilitychange", this._onVis);
      // A dashboard can mount already hidden (opened into a background tab,
      // several tabs restored at once) — sync the loop's initial state instead
      // of waiting for the FIRST visibilitychange to fire.
      if (document.hidden) self.pushEvent("refresh_pause", {});
    },

    destroyed() {
      if (this._onVis) document.removeEventListener("visibilitychange", this._onVis);
    },
  };

  // ── Live time hooks ──────────────────────────────────────────────────────
  // One page-wide scheduler, aligned to the next whole second (never a fixed
  // interval, which drifts), drives every live time and dial; a woken tab or
  // a page restored from the back/forward cache renders at once.
  var ltClients = new Set();
  var ltTimer = null;

  function ltTick() {
    ltTimer = null;
    ltClients.forEach(function (c) {
      c.render(false);
    });
    if (ltClients.size) ltTimer = setTimeout(ltTick, 1000 - (Date.now() % 1000) + 5);
  }

  function ltJoin(client) {
    ltClients.add(client);
    if (!ltTimer) ltTimer = setTimeout(ltTick, 1000 - (Date.now() % 1000) + 5);
  }

  function ltLeave(client) {
    ltClients.delete(client);
    if (!ltClients.size && ltTimer) {
      clearTimeout(ltTimer);
      ltTimer = null;
    }
  }

  if (typeof document !== "undefined" && !window.__pkLiveTimeWake) {
    window.__pkLiveTimeWake = true;
    var wake = function () {
      if (document.hidden) return;
      ltClients.forEach(function (c) {
        c.render(true);
      });
    };
    document.addEventListener("visibilitychange", wake);
    window.addEventListener("pageshow", wake);
  }

  // `DashboardLiveTime` — one element of `live_time/1`. Its <time> child is
  // `phx-update="ignore"`, so a re-render never writes the server snapshot
  // back over the ticking text; the zone, format and hour cycle travel in
  // data-* attributes on this root, re-read in `updated()`.
  window.PhoenixKitDashboardsHooks.DashboardLiveTime = {
    mounted() {
      this.read();
      ltJoin(this);
      this.render(true);
    },
    updated() {
      this.read();
      this.render(true);
    },
    destroyed() {
      ltLeave(this);
    },
    read() {
      this.zone = ltZone(this.el);
      this.format = this.el.getAttribute("data-format") || "time";
      this.cycle = this.el.getAttribute("data-hour-cycle") || "auto";
      this.locale = ltLocale(
        this.el.getAttribute("data-locale") || document.documentElement.lang,
        navigator.language
      );
      this.time = this.el.querySelector("time");
      // A fixed instant (a countdown's target, a "since"): data-at is an ISO
      // UTC instant, data-at-wall a wall time in the zone.
      var iso = this.el.getAttribute("data-at");
      var wall = this.el.getAttribute("data-at-wall");
      this.at = iso ? Date.parse(iso) : wall ? ltWallToMs(wall, this.zone) : null;
      if (this.at !== null && isNaN(this.at)) this.at = null;
    },
    flag(name, on) {
      if (on && !this.el.hasAttribute(name)) this.el.setAttribute(name, "");
      if (!on && this.el.hasAttribute(name)) this.el.removeAttribute(name);
    },
    render(force) {
      if (!this.time) return;
      var now = Date.now();
      var f = this.format;
      var instant = this.at !== null ? this.at : now;
      var text = null;
      try {
        if (f === "countdown") {
          if (this.at === null) return;
          var c = ltCountdown(now, this.at, this.locale);
          this.flag("data-past", c.past);
          this.setCountdown(c);
        } else if (f === "relative") {
          if (this.at === null) return;
          text = ltRelative(now, this.at, this.locale);
        } else if (f === "day_rel") {
          text = ltDayLabel(ltDayDiff(now, this.zone), this.locale);
        } else if (f === "offset_diff") {
          var mine = -new Date(now).getTimezoneOffset();
          text = ltDiffLabel(ltZoneOffset(now, this.zone) - mine, this.locale);
        } else if (f === "datetime") {
          text = ltDateTime(instant, this.zone, this.locale, this.cycle);
        } else {
          var p = ltParts(instant, this.zone, this.locale, this.cycle);
          if (p.fallback) this.el.setAttribute("data-fallback", "1");
          if (f === "time") {
            this.setTime(p);
            var h = ltWall(instant, this.zone).h;
            this.flag("data-night", h < 6 || h >= 20);
          } else {
            text = f === "date_short" ? p.dateShort : f === "date_long" ? p.dateLong : p.offset;
          }
        }
      } catch (_e) {
        return;
      }
      if (text !== null && this.time.textContent !== text) this.time.textContent = text;
      // The machine-readable instant: a fixed one as it is, now refreshed
      // once a minute.
      if (this.at !== null) {
        var iso = new Date(this.at).toISOString();
        if (this.time.getAttribute("datetime") !== iso) this.time.setAttribute("datetime", iso);
      } else if (force || new Date(now).getSeconds() === 0) {
        this.time.setAttribute("datetime", new Date(now).toISOString());
      }
    },
    setCountdown(c) {
      var t = this.time;
      var parts = ["pk-lt-days", "pk-lt-dshort", "pk-lt-hm", "pk-lt-sec"];
      var els = parts.map(function (cls) { return t.querySelector("." + cls); });
      if (els.some(function (e) { return !e; })) {
        t.textContent = "";
        els = parts.map(function (cls) {
          var e = document.createElement("span");
          e.className = cls;
          t.appendChild(e);
          return e;
        });
      }
      var vals = [c.daysLong ? c.daysLong + " " : "", c.daysShort ? c.daysShort + " " : "", c.hm, c.sec];
      els.forEach(function (e, i) {
        if (e.textContent !== vals[i]) e.textContent = vals[i];
      });
    },
    setTime(p) {
      var t = this.time;
      var hm = t.querySelector(".pk-lt-hm");
      var sec = t.querySelector(".pk-lt-sec");
      var period = t.querySelector(".pk-lt-period");
      if (!hm || !sec) {
        t.textContent = "";
        hm = document.createElement("span");
        hm.className = "pk-lt-hm";
        sec = document.createElement("span");
        sec.className = "pk-lt-sec";
        t.appendChild(hm);
        t.appendChild(sec);
      }
      if (p.period && !period) {
        period = document.createElement("span");
        period.className = "pk-lt-period";
        t.appendChild(period);
      }
      if (hm.textContent !== p.hm) hm.textContent = p.hm;
      if (sec.textContent !== p.sec) sec.textContent = p.sec;
      if (period) {
        // Where the language puts it: before the time (ko, zh) or after.
        if (p.periodFirst && t.firstChild !== period) t.insertBefore(period, hm);
        if (!p.periodFirst && t.lastChild !== period) t.appendChild(period);
        var text = p.period ? (p.periodFirst ? p.period + " " : " " + p.period) : "";
        if (period.textContent !== text) period.textContent = text;
        period.hidden = !p.period;
      }
    }
  };

  // `DashboardClockFace` — the analog dial. CSS animations turn the hands
  // from the phase in --pk-h/m/s (seconds into the half-day, hour, minute);
  // this re-phases them from the browser's clock in the dial's zone: on
  // connect, on waking, every 15 minutes, and at once when the zone's offset
  // changes (daylight saving). With reduced motion the hands are paused and
  // stepped here every 30 seconds instead.
  window.PhoenixKitDashboardsHooks.DashboardClockFace = {
    mounted() {
      this.zone = ltZone(this.el);
      this.reduced =
        window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
      ltJoin(this);
      this.render(true);
    },
    updated() {
      this.zone = ltZone(this.el);
      this.render(true);
    },
    destroyed() {
      ltLeave(this);
    },
    render(force) {
      var now = Date.now();
      var every = this.reduced ? 30000 : 900000;
      var v;
      try {
        v = faceVars(now, this.zone);
      } catch (_e) {
        return;
      }
      // An hour hand that drifts from the wall time means the offset moved.
      var drift = this.last ? Math.abs(((v.h - this.last.h - (now - this.lastAt) / 1000) % 43200 + 43200) % 43200) : 0;
      var shifted = drift > 5 && drift < 43195;
      if (!force && !shifted && this.lastAt && now - this.lastAt < every) return;
      this.el.style.setProperty("--pk-h", v.h.toFixed(3));
      this.el.style.setProperty("--pk-m", v.m.toFixed(3));
      this.el.style.setProperty("--pk-s", v.s.toFixed(3));
      this.last = v;
      this.lastAt = now;
    }
  };

})();
