# The grid and the layout model

How a dashboard canvas is rendered, placed, fitted and dragged — the grid
lattice, the two dashboard types, and the hooks that enhance them.

Rules for this live in [AGENTS.md](../../AGENTS.md) → Architecture and Conventions.

## The grid (Phoenix-first, no module JS)

The builder grid is **server-rendered HEEx + a CSS grid** — each widget is anchored
at its placement's explicit cells (`grid-column/-row: <x+1> / span <w>`) on the
active layout. The board **fills its pane's width** (the layout's `cols` divide
it) and every **row is a real 25px** (`Lattice.cell/0`; `grid-template-rows:
repeat(N, 25px)` plus `grid-auto-rows`), so the board **grows downward** and the
page — or the builder's pane — scrolls; nothing is scaled. In the builder
the board is the size's own height (its `rows`: Computer 30, iPad 41, Phone 25,
editable beside the columns) and keeps it while you drag, drop and resize —
those stop at its bottom edge; only a widget already lower makes it taller
(Max, 2026-12-13: it grew under every low drop). A widget's `size` is
true: `h` rows are `h * 25`px on every screen, which is what lets a
list widget count the rows that fit (2026-12-01: under the old fixed-screen
artboard the board shrank on a laptop, the widgets' row math assumed 25px, and
lists were cut mid-row). In the builder the dot guides are on by
default, and the board has a visible edge; a viewer gets exactly the widgets'
rows. The builder previews each size at its own width (`width`: iPad 775px,
Phone 345px — what those devices give the board, not their screen widths;
the sizes measure the board, see `Layouts`). It renders and is readable **without any JavaScript**, and every
mutation re-renders normally — there is **no** `phx-update="ignore"` and no
client-owned DOM.

**Free placement.** Every grid write settles the layout through
`Grid.settle/3`: the widget being moved, resized or dropped in keeps the cell it
was given; every other widget, in reading order, keeps its cell unless something
already placed overlaps it, and then moves DOWN to the first free row in its own
columns. Nothing moves up, so a gap the owner left stays (Max, 2026-12-12: a
clock dropped in the bottom-left corner floated up to its neighbour under the
old push-and-compact). **Tidy up** (`Grid.pack_up/2`, `Dashboards.tidy_layout/2`)
floats everything up once, on request. Nothing is ever refused (2026-12-01:
"they weren't snapping even though it looked like they should").

**Sizes.** A grid dashboard's layouts are screen sizes (`Layouts`): Computer
(64 columns, from a 900px board), iPad (32, from 640px) and Phone (16, below), plus
custom ones from "+" (a wall TV), each with its own arrangement. A viewer's
board is "auto" by default: `BuilderComponents.auto_grid` renders every size's
cell on each card as CSS variables and a container query on the board's own
width (`@container pkboard (min-width: …)`) picks the widest size whose
`min_width` it reaches — no detection script, no loading state, live on a
resize or a turned iPad. A size with `min_width: nil` is shown only when chosen
(the viewer's select, or `?layout=<id>` on a placed page). A size nobody has
arranged is **derived** at render from `Layouts.source_id/2` (normally
Computer): source reading order, widths scaled to its columns (never under the
widget's minimum), heights kept, flowed into rows below anything already
arranged there (`Dashboards.flow_rows/4`) — so a widget added on one size appears
at the bottom of the others. A row is stretched to the full width when the next
widget did not fit or its leftover is narrower than any widget, and on a size
narrower than the source the last row is too: a phone gets one full-width widget
per row, an iPad rows with no gap at the end. The first
edit on a size pins the derived cells; **Reset from …**
(`Dashboards.reset_layout/2`) forgets them again. A list stored before sizes
(no `config["sizes"]`) reads as its first layout becoming Computer, the rest
chosen-only, iPad and Phone added (2026-07-14 had removed the old device tiers
for their open-time detection; sizes in CSS need none).

**Drag-to-place** is progressive enhancement via the module's own
**`DashboardGridDrag`** hook: in edit mode the WHOLE card is the handle
(`.pk-drag-handle` on the card; presses on its links, buttons and fields are
ignored), and the card's controls are a small pill in its top-right corner
(`.pk-widget-chrome`, shown on hover/focus, always on touch) that never covers
the widget. A floating clone follows the cursor; on every cell change the hook
runs `settle` (the bundle's copy, step for step) with the dragged widget pinned
at the cell under the clone's top-left, and moves EVERY card to its settled
cell — so the preview is exactly the layout the drop stores. The drop pushes
`move_widget_grid %{id, x, y}` (the pointed-at cell; the server pins it there
and settles identically). The two `settle`s are held to the same cases
(`test/js/settle_cases.json`, run by `test/settle_test.exs` and
`test/js/settle.test.cjs`, plus randomised layouts checked for overlaps and
nothing moving up). **Catalog drag-out** (`DashboardCatalogDrag`) does the same with a
phantom of the new widget: the placed ones make room live, a dashed footprint
shows where it lands, and the drop pushes `add_widget_at %{key, x, y}` (grid)
or `add_widget_px %{key, fx, fy}` (pixel canvas); leaving the board puts
everything back. **Resize** is the bottom-right grip (`DashboardResize`):
pixel-smooth while dragging, snapping to whole cells clamped to the widget's
min/max and the columns left at its `x` — never cut short by a neighbour, which
is pushed live instead — then `resize_widget_to %{id, w, h}`. No-JS fallbacks:
the Settings modal's Width/Height + Column/Row inputs (grid) and Width/Height +
X/Y px inputs (pixel). All placement drags **edge auto-scroll** the pane.

The module hooks ship via `js_sources/0` (`priv/static/assets/phoenix_kit_dashboards.js`):
`DashboardGridDrag`, `DashboardCatalogDrag`, `DashboardFreeDrag` (free canvas —
moves the card via `left/top` and pushes `move_widget_to %{id, fx, fy}` in
exact px), `DashboardResize`, the pixel canvas's `DashboardFreeFit`,
`DashboardFullscreen`, `DashboardVisibility` (pauses
the server's refresh loop while the tab is hidden), and two kept by name only:
`DashboardGridFit` (a no-op now that the grid is plain CSS) and
`DashboardFitScreen` (its button is gone). All are enhancement only. Do not
introduce inline-`<script>` hooks — they break on LiveView navigation; ship any
hook via `js_sources/0`.

## Dashboard type (fixed at creation) & the layout model

A dashboard's **type is chosen at creation** (`config["type"]` = `"grid"` | `"pixel"`)
and is fixed — there is no runtime toggle (`Dashboard.type/1`; legacy `config["mode"]`
`"free"`→`"pixel"` still maps; `Dashboard.layout_mode/1` derives `"free"`/`"grid"` from
type for the builder's internal render switch).

**Geometry is embedded per widget** (`PhoenixKitDashboards.Layout`) so add/remove is
atomic — a widget item is `%{id, widget_key, settings, view, "pixel" => %{fx,fy,fw,fh},
"bp" => %{<layout_id> => %{x,y,w,h,hidden,pos}}}`. The grid-placement JSONB key stays
`"bp"` for back-compat, but it is keyed by **layout id** (`"l1"`, …), not a device
breakpoint — the code accordingly names the argument `layout_id` (only the storage key
keeps the pre-lattice `bp`/"tier" vocabulary).
`Layout.pixel/1` + `placement/2` default and fall back to the legacy flat shape
(`pos` is the legacy-order tiebreaker; items without stored `x`/`y` are packed at
render and pinned on their first edit).

- **`"grid"` — columns across, real rows down.** A grid dashboard is an
  ordered list of screen sizes in `config["layouts"]`
  (`[%{"id","name","cols","rows","min_width","width"}]`,
  `Dashboards.layouts/1`; defaults Computer / iPad / Phone, see "Sizes"
  above); the builder shows them as a tab strip
  (`[Computer] [iPad] [Phone] [+]`, a gear with Rename/Delete, the column
  count, Screens — when the size shows automatically and its preview width —
  and Reset from …, then Tidy up). "+" instant-creates "Size N" copying the
  active size's columns + cells (doubles as duplicate), shown only when
  chosen, and drops into inline rename. The last layout can't be deleted; deleting one strips its
  per-widget placements (widgets are dashboard-level and live on elsewhere).
  A layout's `cols` divide the board's width; its stored `rows` is kept but no
  longer bounds anything (placements are capped only by `Grid.max_rows/0`).
  `set_grid_dims/4` clamps the columns to Lattice bounds and never below the
  occupied extent. Widget spans are lattice units (note 16×8 default, min
  8×4; visual gap = the card's own `m-[2px]`). **Widget content self-fits**
  via container queries (`[container-type:size]` + `cqmin`/`cqh` type) — the
  view (detailed/dense/…) is user-chosen (cycle button in the card's pill,
  `cycle_view`) and honored verbatim at ANY box size — never silently switched.
  On the grid the view is PER LAYOUT, stored on that layout's placement as
  `"view"` (`Layout.view/2` resolves override → instance default;
  `set_layout_view/4` writes it). On a viewer's auto board each widget is
  drawn once, with the FIRST size's view (`Layouts.render_layout_id/2`, which
  the refresh loop uses too); a size chosen explicitly shows its own. The pixel canvas has no layouts, so there
  the view stays instance-level; list widgets take an "items: N" slot budget
  (body divides into N fixed slots + a "+N more" line; see `ModuleStatsWidget`
  for the worked pattern). Widgets never overlap; a widget without a stored
  placement in a size is derived from the source size (see "Sizes"; with no
  other size, packed first-fit at its TYPE default span), and it pins on
  first edit. The **Show-grid toggle**
  (on by default while editing) paints a dot lattice as a CSS background — a
  column's width across, 25px down — with zero extra DOM.
- **`"pixel"` — an absolute pixel canvas**: drag/resize anywhere, exact px in
  `pixel.fx/fy/fw/fh`, no snapping. Widgets may **overlap deliberately** — each
  widget bar has bring-to-front / send-to-back (`restack_widget_px/3`, a `"z"`
  key in the pixel map that survives moves since `put_pixel` merges). No Layout
  bar and no zoom control (pixel has no tiers; fit-to-width handles scale). The
  **`DashboardFreeFit`** hook scales the canvas via `transform: scale` to **fill
  the container width** AND grows its height to at least the pane's (edge-to-edge,
  no gap around the canvas; a loading spinner covers the pane until the fit
  reveals it) — re-fit by a `ResizeObserver` (`scrollbar-gutter: stable` prevents
  a feedback loop); a `.pk-free-spacer` gives the scroll extent. `transform:
  scale` (not CSS `zoom`) so the drag/resize hooks' `rect.width/offsetWidth`
  reads the exact scale. Move = `DashboardFreeDrag` (`left/top`, pane-scroll
  compensated); resize = the corner grip in px.

Both types render + are operable without JS (grid: Settings modal size +
Column/Row inputs; pixel: modal size + X/Y px inputs).
