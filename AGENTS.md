# AGENTS.md

Guidance for AI agents working on `phoenix_kit_dashboards`.

## Overview

`phoenix_kit_dashboards` lets users build dashboard pages out of **widgets**
contributed by any PhoenixKit module. It implements the `PhoenixKit.Module`
behaviour for zero-config auto-discovery. A widget *type* is a plain map a
provider returns from `phoenix_kit_widgets/0`; a dashboard is a user-owned 2D
canvas of placed widget *instances*, persisted as a JSONB `layout` list, scoped
personal / system / role.

- **Depends on:** `phoenix_kit` `>= 3.13.0 and < 4.0.0` (Hex — the edit form calls
  core's `PhoenixKitWeb.PageHeading`, and core's `leaf ~> 0.15` guarantees the Leaf
  `style_nonce`; `Web.CSP` calls core's `PhoenixKitWeb.CSP`, there since 3.10.0) and `db_connection >= 2.10.3`
  (Hex — a security floor for advisory EEF-CVE-2026-133555: db_connection arrives
  transitively via core's ecto_sql, whose `~> 2.9` alone still admits the vulnerable
  release, and a library's own lock never constrains the host, so the floor is a
  requirement in `mix.exs`, not just a lock entry). No sibling `phoenix_kit_*` deps —
  the widget contract is duck-typed, so a provider is never a dependency.
- **Consumed by:** nothing. The dependency arrow points one way (a provider
  exposes `phoenix_kit_widgets/0`; this module discovers it at runtime).
  `phoenix_kit_projects` additionally consumes the duck-typed
  `phoenix_kit_project_extensions/0` entry this module exports.
- **Admin surface:** one visible tab **Dashboards** (`/admin/dashboards`,
  priority 650, group `:admin_modules`) plus hidden tabs —
  `dashboards/new`, `dashboards/:uuid/edit` (form), `dashboards/:uuid`
  (builder) and `dashboards/kit` (the widget kit, `dashboards.manage`), one VISIBLE subtab **Places** (`dashboards/places`, the placement
  control screen) — plus one generated tab per declared `:module_tab` slot at
  `dashboards/places/<slug>`, hung under the DECLARING module's sidebar entry.
- **Module key** `"dashboards"`; settings prefix `dashboards_` (only
  `dashboards_enabled` today).

## What this module does NOT do

- **No DDL of its own beyond adopting `phoenix_kit_dashboards`' existing
  shape** — see "Database & migrations". `PhoenixKitDashboards.Migrations`
  owns that table's FUTURE shape; it does not create any OTHER table.
- **No Ecto repo** — DB access goes through `PhoenixKit.RepoHelper.repo/0`.
- **No `route_module/0`** — every page is an `admin_tabs/0` entry with
  `live_view:` set (single-page pattern, like `phoenix_kit_locations` /
  `phoenix_kit_catalogue`). `route_module/0` is only for locale-prefixed route
  variants; adding one here would register the same paths twice.
- **No dependency on widget providers** — a provider must stay usable without
  this package installed.
- **No one-click presets** — a new dashboard starts empty (see TODOs).
- **No DDL for placements either** — they live in the `dashboards_placements`
  setting and in each personal dashboard's own `config["slot"]`.
- **No slot invented for a module that did not declare one.** Core groups
  sub-tabs by parent id with no ownership check, so this module *could* inject
  a tab anywhere; declaring a slot is the consent, and nothing appears without
  one.
- **No device detection in code** — a viewer's grid board shows the size
  (Computer / iPad / Phone / custom) that fits it through CSS container
  queries alone; nothing measures the screen and nothing waits to render.

## Commands

```bash
mix deps.get
createdb phoenix_kit_dashboards_test          # once; DB-backed tests are tagged :integration and auto-skip without it
mix test
mix precommit                # compile --warnings-as-errors + format + credo --strict + dialyzer; run before every commit
```

`phoenix_kit*` deps resolve from Hex. To run against a local checkout, export
`<APP>_PATH` (the dep's app name upper-cased plus `_PATH`); `pk_dep/3` in
`mix.exs` swaps the Hex pin for a `path:` dep at resolve time. Unset means the
Hex pin, so `mix hex.publish` is unaffected. Run `mix deps.get` with the var
exported before the first `mix test` (a stale lock aborts on the optional
`igniter` dep), and never commit a hand-edited `path:` tuple.

```bash
PHOENIX_KIT_PATH=../phoenix_kit mix deps.get && PHOENIX_KIT_PATH=../phoenix_kit mix test
```

`MIX_ENV=test mix test.setup` creates the test database and `MIX_ENV=test mix
test.reset` drops and recreates it. Both need `MIX_ENV=test`: `Test.Repo` is
compiled only in that environment, so the alias fails with `:nofile` in `dev`.

Repo-local aliases:

- `mix quality` — `format` + `credo --strict` + `dialyzer` (applies formatting).
- `mix quality.ci` — `format --check-formatted` + `credo --strict` + `dialyzer`: it CHECKS formatting rather than applying it, so run `mix format` first.
- `mix test.reset` — drops the test database and recreates it. It refuses to run
  while `PGDATABASE` is set, since `ecto.drop` would otherwise drop that (shared) database.

## Conventions

- **Module key** `"dashboards"`, used identically in every callback, the
  permission key and `update_boolean_setting_with_module/3`.
- **Tab ids** are prefixed `:admin_` (`:admin_dashboards`, …); **URL segments use
  hyphens**.
- **Paths** always come from `PhoenixKitDashboards.Paths`
  (`index/0`, `new/0`, `edit/1`, `builder/1`), which routes through
  `PhoenixKit.Utils.Routes.path/1` so the host's PhoenixKit URL prefix and
  locale are honoured. Never hardcode `/admin/dashboards`.
- **Routing** is the single-page pattern: pages are `admin_tabs/0` entries with
  `live_view:` set; hidden ones carry `visible: false` and a `parent:`, and the
  `:uuid` dynamic segment is spliced verbatim into the generated route. Never
  hand-register these routes in a host router, and do not add `route_module/0`.
- **LiveView macro:** admin LiveViews (`DashboardsLive`, `BuilderLive`,
  `DashboardFormLive`) use `use PhoenixKitWeb, :live_view`;
  `BuilderComponents` uses `use PhoenixKitWeb, :html`. `ProjectDashboardLive`
  is plain `use Phoenix.LiveView` because it is embedded as a tab inside the
  projects hub rather than mounted as an admin page. Widgets are
  `Phoenix.LiveComponent`s. No template wraps in `LayoutWrapper` — core's admin
  layout already surrounds them.
- **Gettext:** this module ships its **own** backend
  (`PhoenixKitDashboards.Gettext`, `priv/gettext/{en,et,ru}`). Every
  LiveView/component adds `use Gettext, backend: PhoenixKitDashboards.Gettext`
  explicitly, **after** `use PhoenixKitWeb, :live_view`/`:html` — the later
  `use Gettext` shadows core's backend, so the ordering is load-bearing.
  Extract/merge with `mix gettext.extract --merge`.
  - `Web.Helpers.translate_catalog/1` is the runtime path for catalog **data**
    (widget names/descriptions/view names/settings labels — plain strings that
    arrive from the provider contract) via
    `Gettext.gettext(PhoenixKitDashboards.Gettext, string)`.
  - Because `mix gettext.extract` cannot see a literal behind a variable, every
    such msgid needs a **noop anchor**: `Widgets.__catalog_strings__/0`
    (`gettext_noop/1`) pins the built-in widgets' catalog strings, and
    `translatable_labels/0` (`dgettext_noop/2`) pins the four tab labels (one of
    which doubles as the permission label) that `Tab.localized_label/1` and
    `Permissions.localized_module_label/1` translate at render time through each
    declaration's `gettext_backend`/`gettext_domain`.
- **JS hooks** ship as a prebuilt bundle declared by `js_sources/0`
  (`priv/static/assets/phoenix_kit_dashboards.js`, global
  `PhoenixKitDashboardsHooks`): `DashboardGridDrag`, `DashboardCatalogDrag`,
  `DashboardFreeDrag`, `DashboardResize`, `DashboardGridFit`,
  `DashboardFreeFit`, `DashboardFitScreen`, `DashboardFullscreen`,
  `DashboardVisibility`, `DashboardLiveTime`, `DashboardClockFace`. They are **enhancement only** — both dashboard types
  render and stay fully operable without JavaScript through the Settings
  modal's size / Column-Row / X-Y inputs. The only `phx-update="ignore"` is
  `live_time/1`'s inner `<time>`, whose text the browser keeps. Never register a hook from an inline `<script>`:
  morphdom does not execute inserted script tags, so the hook vanishes on
  LiveView navigation.
- **Tailwind:** `css_sources/0` returns `[:phoenix_kit_dashboards]`; core's
  `:phoenix_kit_css_sources` compiler wires the host's `@source` at compile
  time, so templates are scanned with no host configuration.
- **Page layout:** an admin page wraps in
  `<div class="flex flex-col mx-auto max-w-5xl px-4 py-6 gap-6">` and carries
  **no in-page `<h1>`** — the admin header breadcrumb already renders
  `@page_title`, so the page reclaims the space. Embedded surfaces
  (`AdminHomeLive`, `ProjectDashboardLive`) add no container of their own: the
  host page already pads them.
- **Every name is a link.** A place opens its page, a dashboard opens its
  builder — from Places, the library and a slot header alike.
- **Form components** come from core:
  `PhoenixKitWeb.Components.Core.{Input, Select, Textarea, Checkbox}`
  (`<.input>` / `<.select>` / `<.textarea>` / `<.checkbox>`), which render the
  daisyUI 5 `<label class="select">` wrapper. Never put the `select` class
  directly on a `<select>`.
- **`enabled?/0`** reads `dashboards_enabled`, rescues and catches `:exit`, and
  returns `false` on any failure. `enable_system/0` also calls
  `Registry.refresh/0` so a provider enabled alongside this module is picked up
  without a BEAM restart.
- **Activity logging:** every mutating context function takes `opts \\ []` and
  logs through core's `PhoenixKit.Activity.log/3`, which never raises, so a
  logging failure never crashes the mutation. LiveViews thread the actor with
  `Web.Helpers.actor_opts/1` (core's `PhoenixKitWeb.Actor`). `save_layout/2` is the drag/resize
  hot path and is deliberately **not** logged.
- **Dashboard type is fixed at creation** — `config["type"]` is `"grid"` or
  `"pixel"` and there is no runtime toggle (legacy `config["mode"]` `"free"`
  still maps to `"pixel"`). A type change means creating a new dashboard.
- **Scopes and sharing:** `personal` (owner-private) / `system` (shared with
  everyone) / `role` (visible to a role's members).
  - **Role-scope creation is hidden in the UI**: the form page authors
    personal/system only. The backend keeps full role support
    (`list_for_user/2` role visibility, the handler path), and an
    already-role-scoped dashboard is grandfathered on its edit page (role picker
    from core `Roles.list_roles/0`) so a save cannot silently convert it.
  - The manage page **clones** any visible dashboard into a private copy and
    gates visibility/delete via `Web.Helpers.viewable_by?/2` and
    `manageable_by?/2` (context-side: `Dashboards.visible_to?/3`).
    `list_for_user/2` takes the user's role uuids so role dashboards surface for
    their members. The form offers "Shared" only to a holder of
    `dashboards.manage`, and save refuses a shared or role visibility without it.
  - Only `system` dashboards may back a project-extension tab
    (`project_dashboard_options/0` lists exactly those) — personal and role
    dashboards carry per-user visibility a project-wide tab cannot honour.
- **One write choke point:** every mutation reaches the database through the
  context's private `persist/1`, which owns both live sync (broadcast) and the
  optimistic lock. Do not add a second write path.
- **UUIDv7 primary keys** (`@primary_key {:uuid, UUIDv7, autogenerate: true}`)
  and `use PhoenixKit.SchemaPrefix` on every table-backed schema.
- **Content-Security-Policy:** everything rendered must work under a host policy
  that allows inline code by nonce only (core:
  `guides/content-security-policy.md`); see the "Content-Security-Policy"
  section below.

### Content-Security-Policy

- **The module's own tags and handlers.** An inline `<style>` / `<script>` takes
  `nonce={PhoenixKitDashboards.Web.CSP.nonce(:style)}` (`:script`), which reads
  core's `PhoenixKitWeb.CSP` (`nil` with no nonce configured: no attribute);
  templates call this wrapper, never core's module directly. No inline event handlers
  (`onclick=` …): use a `phx-` binding or a hook in the bundle. A view on bare
  `Phoenix.LiveView` (the embedded `AdminHomeLive`, `ProjectDashboardLive`)
  needs `on_mount PhoenixKitDashboards.Web.CSP`, because `live_render/3` skips
  the live session's `on_mount`. A `<style>` / `<script>` the bundle would
  create is stamped first with `window.PhoenixKitInternals &&
  window.PhoenixKitInternals.adoptStyle &&
  window.PhoenixKitInternals.adoptStyle(el)`; styling through `el.style.*` is
  not affected by the policy.
- **Leaf renders an inline `<style>` and `<script>` of its own.** Its one render
  here is a `:text` widget setting (the Note's Body) in the builder's settings
  modal (`BuilderComponents.settings_field/1`). It passes
  `script_nonce={PhoenixKitDashboards.Web.CSP.nonce(:script) || ""}` and
  `style_nonce={PhoenixKitDashboards.Web.CSP.nonce(:style)}`; every new Leaf
  render does the same.
- **Render Leaf as `<.live_component module={Leaf}>`**, the one form the CSP
  source test and the settings-id contract are written against. This module has
  no Leaf requirement of its own; core's floor (3.13.0) requires `leaf ~> 0.15`,
  so `style_nonce` (Leaf 0.13.5) is always honoured. With a style nonce Leaf also moves its `style`
  attributes aside for its hook to apply, so the `leaf.js` the page serves must
  match the Hex package.
- **How the nonces get there.** The modal opens on an event, so Leaf is never in
  the first (dead) render; `BuilderLive` is routed into core's admin live
  session and does `use PhoenixKitWeb, :live_view`, which restores the nonces
  in the connected process. The embedded views render no Leaf. The module
  renders no `<iframe srcdoc>`.

Guarded by `test/csp_inline_tags_test.exs` (sources: inline tags, handlers, the
bundle, both nonces on every Leaf render) and
`test/web/builder_live_csp_test.exs` (the rendered editor with and without
nonces, `BuilderLive`'s `on_mount`). The embedded views' `on_mount` is covered by the nonce
tests in `test/web/admin_home_live_test.exs` and
`test/web/project_dashboard_live_test.exs`.

### Landmines

- Tabs generate routes in declaration order: the static `dashboards/new` MUST be
  declared before the dynamic `dashboards/:uuid`, or the builder route swallows
  the create page.
- A catalog string that reaches gettext through a variable (widget names, view
  names, settings labels, tab/permission labels) is invisible to
  `mix gettext.extract` — if the msgid is not pinned by
  `Widgets.__catalog_strings__/0` or `translatable_labels/0`, it silently never
  enters `default.pot` and renders untranslated.
- The Registry catalog's **structure** is memoized in `:persistent_term`: a
  newly installed provider, a changed widget definition (`views`,
  `settings_schema`, `refresh_interval`) or a computed option list (e.g. the
  module-stats picker) does not appear until `Registry.refresh/0` runs.
  Enablement and permissions are re-checked live and need no refresh.
- `BuilderLive.render/1` reads `@phoenix_kit_current_scope` strictly, so
  `Test.Hooks`'s `nil` branch must still assign it (as `nil`); dropping that
  branch raises `KeyError` in every builder test that sets no scope.
- Placement edits persist via `Ecto.Changeset.force_change/3`: `materialize_grid`
  pre-mutates the struct in memory, so a plain `change/2` diffs against the
  materialized copy and silently skips the write when the edit equals the packed
  values.
- A `:module_tab` slot's URL is built by THIS package
  (`dashboards/places/<slug>`), never inside the declaring module's namespace.
  Routes are generated per module in declaration order, so a slot naming
  `projects/dashboard` is swallowed by that module's dynamic `projects/:id`
  and renders its show page against the literal id `"dashboard"`. The sidebar
  position comes from `parent_tab`, which is independent of the URL. The
  top-level Dashboards tab therefore cannot use a plain `:prefix` match — it
  would light up alongside the slot's own tab for one page — so it carries a
  regex excluding `dashboards/places/<slug>`, and the Places screen itself
  matches `:exact`.
- The slot catalog must be discovered through **`ModuleDiscovery`** (a beam
  scan) as well as `ModuleRegistry` (a runtime `:persistent_term`). Slot tabs
  feed `admin_tabs/0`, which core turns into ROUTES at **compile** time, when
  the runtime registry is still empty — registry-only discovery produced no
  slot routes at all, then memoized the empty catalog for the life of the BEAM.
  `refresh/0` only caches a catalog built from a populated module list.
- A **bind** lives on the layout item beside `settings`, never inside it: a
  marker stored in a uuid-shaped settings field is eaten by validation and
  makes the settings form display a value the widget is not using.
- An instance saved before binds existed has no bind, and its stored id is
  treated as a **pin**. Never reinterpret a saved selection as "this page's" —
  that silently changes which record someone's board shows.

## Architecture

```
lib/phoenix_kit_dashboards.ex          # PhoenixKit.Module callbacks + both provider contracts
lib/phoenix_kit_dashboards/
  migrations.ex                        # module-owned migration chain (pkd_schema:<N> marker)
  dashboards.ex                        # context: CRUD, placement, live sync, optimistic lock
  schemas/dashboard.ex                 # the phoenix_kit_dashboards schema (JSONB layout + config)
  widget.ex                            # widget TYPE struct + from_map/2 normalization
  registry.ex                          # provider discovery + :persistent_term catalog
  widgets.ex, widgets/*.ex             # built-in widgets (note, clock, world clock, countdown, module stats)
  layout.ex, grid.ex, lattice.ex, sizing.ex, layouts.ex  # geometry + placement engine
  slot.ex, slots.ex                    # the SLOT contract + its catalog (mirrors widget.ex/registry.ex)
  placements.ex                        # dashboard -> slot -> audience, and resolution
  binds.ex                             # host-side resolution of a widget's context subject
  refresh.ex                           # the shared widget refresh loop (all four surfaces)
  paths.ex, gettext.ex
  web/                                 # DashboardsLive, DashboardFormLive, BuilderLive,
                                       # PlacesLive, SlotLive, AdminHomeLive,
                                       # ProjectDashboardLive, BuilderComponents,
                                       # SlotComponents, Helpers
priv/static/assets/phoenix_kit_dashboards.js   # the js_sources/0 hook bundle
```

Key modules:

- `PhoenixKitDashboards` — `PhoenixKit.Module` callbacks (`module_key`,
  `enabled?`, `enable_system`/`disable_system`, `version`, `admin_tabs`,
  `permission_metadata`, `css_sources`, `js_sources`, `get_config`) plus
  `phoenix_kit_widgets/0` and `phoenix_kit_project_extensions/0`.
- `PhoenixKitDashboards.Registry` — convention-based discovery: queries
  `PhoenixKit.ModuleRegistry` and calls `phoenix_kit_widgets/0` on any module
  exporting it (always including this one), memoizes in `:persistent_term`, and
  filters by module enablement + scope permission on every read
  (`visible_for_scope?/2` is the render gate for already-placed widgets too).
- `PhoenixKitDashboards.Widget` — the widget type struct and `from_map/2`, which
  normalizes and sanitizes the plain-map contract; a malformed entry is dropped,
  never allowed to abort catalog discovery.
- `PhoenixKitDashboards.Lattice` / `Layout` / `Grid` / `Sizing` / `Layouts` —
  the 25px square-cell design space and the placement/packing engine.
- `PhoenixKitDashboards.Dashboards` — the context. `persist/1` is the single
  write choke point.
- `PhoenixKitDashboards.Web.Helpers` — `actor_opts/1`, `translate_catalog/1`,
  `viewable_by?/2`, `manageable_by?/2`, `user_role_uuids/1`.

### Widget provider contract

Any module exposes widget types by defining a zero-arity `phoenix_kit_widgets/0`
returning **plain maps** — no dependency on this package, no `@impl`, no new core
callback. A host app that is not a PhoenixKit module declares providers in
config instead: `config :phoenix_kit_dashboards, widget_providers: [MyApp.Widgets]`.

| Key | Required | Meaning |
|---|---|---|
| `key` | yes | Globally unique catalog key (`"emails.deliverability"`). |
| `name` | yes | Display name (translated through `translate_catalog/1`). |
| `component` | yes | A `Phoenix.LiveComponent` module. |
| `module_key` | no | Gates the widget on that module's enablement + permission. Absent = always offered. |
| `default_size` / `min_size` | no | Lattice units. Defaults `%{w: 16, h: 8}` / `%{w: 8, h: 4}`. |
| `max_size` | no | Accepted but **ignored** — every widget may span the full lattice (160). |
| `settings_schema` | no | `[%{key, type, label, options, default, context}]`; types `:string`, `:text`, `:number`, `:boolean`, `:select`, `:datetime` (a wall time `"YYYY-MM-DDTHH:MM"`, a date-and-time input). Select `options` may be `{label, value}` tuples. `context: "<kind>"` marks a field as holding a context subject (see "Slot + placement contracts"). `views: ["analog"]` shows the field only while one of those views is chosen in the settings form; its value is kept when another view is saved. |
| `views` | no | `[%{key, name, min_size}]` named render variants; a view may raise the size floor (`min_size_for/2`). |
| `refresh_interval` | no | Milliseconds, floored to 1000. The host runs one `:refresh_tick` loop and `send_update/2`s each due widget — widgets never subscribe or time themselves (a LiveComponent has no process). |
| `description`, `icon`, `category` | no | Catalog presentation. |

The host renders `<.live_component module={w.component} id={instance_id}
settings={…} view={…} size={%{w:, h:}} scope={…} context={…} />`, so one widget
can render several densities and degrade when small. Each widget owns its own
data loading. `context` is `%{kind => id}` for what the page is about
(`%{"projects.project" => uuid}`), `%{}` on a context-free dashboard; reading it
is optional, because a settings field declaring that kind already arrives in
`settings` resolved to the id. A context id is a selection, not a grant — a
widget re-authorizes the record against `scope`.

`phoenix_kit_project_extensions/0` is the same style of duck-typed contract in
the other direction: it offers `phoenix_kit_projects` a read-only **Dashboard**
tab (`Web.ProjectDashboardLive`) rendering one linked shared dashboard, picked
via `config_schema` from `project_dashboard_options/0`.

### Widget components (the method, 2026-12-11)

The boss: widgets are made from **components refined once and reused**, not
each widget inventing its own card, sizing and states — so improving a part
improves every widget using it. They live here (`PhoenixKitDashboards.Components`)
until something outside dashboards needs them. The clock is the first widget
made this way and the worked example.

- **`frame/1`** — the card: optional `label` / `icon` row (with an
  `:actions` slot at its end), the body, an optional `:footer` link, and `state` (`:ok`, `:loading`, `:empty`,
  `:denied`, `:error`, worded by `state_message`). Its body is a **size
  container named `pkw`**.
- **`live_time/1`** — a time the browser keeps current (`DashboardLiveTime`):
  `format` `:time` / `:date_short` / `:date_long` / `:datetime` /
  `:offset`, the viewer-relative `:day_rel` ("tomorrow") and `:offset_diff`
  ("+7h"), and against a fixed instant `:countdown` (counts up once past;
  the root gets `data-past`) and `:relative` ("5 minutes ago"); `zone` (a
  stored value, `PhoenixKitDashboards.Zones`), `hour_cycle` (`"auto"`,
  `"24h"`, `"12h"`). The instant is `at` (a `DateTime`) or `at_wall`, a
  wall time `"2026-12-24T18:00"` in `zone` that the BROWSER turns into an
  instant (its zone database; the server's is optional). A `:time` root
  gets `data-night` from 20:00 to 06:00 in its zone. The server renders a
  snapshot; the `<time>` is `phx-update="ignore"` so a re-render never
  overwrites the ticking text. No server refresh tick for anything that is
  just "the time". The pure functions behind it are exported for
  `test/js/` (`ltParts`, `ltWallToMs`, `ltCountdown`, …).
- **`dial/1`** — an analog dial in any zone, the hands turned by CSS
  animation from a server-written phase and re-phased by
  `DashboardClockFace`; `numbers` puts 1–12 on it in place of the marks (hidden on a dial under
  110px).
- **`kit_styles/1`** — the components' CSS, once per board (grid and pixel
  modes render it). Container queries and keyframes need real CSS; the tag
  carries the page's nonce.
- **`PhoenixKitDashboards.Zones`** — what a stored zone means and what it
  is called (`display_name/1`: the city, an IANA zone's last part, "UTC",
  "UTC+2"): `"local"` (the
  viewer's own, the default), `"UTC"`, any IANA name, legacy fixed offsets
  (`"UTC+2"`, no daylight saving, kept and still offered). The BROWSER
  resolves zones (Intl carries the IANA database), so city zones work without
  a server time zone database. Unreadable values are `"local"`.

- **`PhoenixKitDashboards.Charts`** (2026-12-21) — figures and charts for
  data widgets: `stat/1` (a label, the number, a comparison coloured by
  which way is good — `better: :up | :down | :none` — with the words always
  beside the colour, a `note` holding the line when there is nothing to
  compare with, an optional `short` value for narrow boxes and a `trend`
  line), `bars/1` (horizontal, optionally segmented), `columns/1` (vertical,
  optionally stacked, `minor` axis labels drop out when narrow), `line/1`
  (one or two series, latest values in words, a screen-reader table) and
  `rows/1` (a record list), `progress/1` (a figure toward a whole or a
  target, with a target mark and an overrun). Shared conventions (in the
  moduledoc): numbers for geometry, `display` for words; `label` names a
  chart for screen readers; `tone` is `:good | :warn | :bad` everywhere;
  `max` fixes a scale (line also `min`), a value beyond it is drawn full and
  marked; `nil` in a line is a gap, a negative goes below a drawn zero line;
  a line takes `format` (scale words and the table) and a dashed `target`.
  Size rules sit AFTER every base rule in `styles/1` — a container query
  adds no specificity, so a rule placed earlier is silently dead. Bars and columns are HTML; SVG only draws a
  line's geometry, with no text inside it. Lengths travel as `--v` in
  `style` attributes (allowed by a nonce-only CSP's `style-src-attr`).
  Lists show whole rows only. The caller passes numbers for geometry and
  strings for display; colours are theme names. Samples on the kit page.
- **`PhoenixKitDashboards.Format`** — numbers in the viewer's language:
  `number/3`, `money/3` (from minor units — cents, or whole yen — in whole
  units, the symbol where the language puts it), `compact/2` and
  `compact_money/3` (`€48k`, `48 tuh €`, up to billions). Grouping uses a
  real no-break space (U+00A0).

**How a widget is built:**

1. Data in `update/2`; markup from components. Render **every level of
   detail** and let `@container pkw (min-width: …) and (min-height: …)` rules
   reveal it by the box's REAL size — never server arithmetic on `size.w`
   (a column's width changes with the screen). `size.h` counts rows: 25px each, grown up to 45px when
   the board fills a tall window (`DashboardGridFit`), so never derive pixels from it.
2. Type grows with the box (`cqh` / `cqw`) between a readable floor and a
   ceiling; detail appears and disappears at breakpoints, the text never
   shrinks below the floor.
3. Theme colours only (`var(--color-base-content)` and mixes,
   `--color-primary`): light and dark both work with nothing extra.
4. **The bar:** it reads well in every box on the kit page
   (`dashboards/kit`, `Web.KitLive`: tiny 96×56 to wall 640×400, light and
   dark), on a board, and on the Phone size. Add the widget to the
   kit page (`KitLive.samples/0`: a widget, a view and its settings);
   take before/after
   screenshots there. The kit page drops the admin `max-w-5xl` container on
   purpose: its widest box is 640px and a row holds several.
5. Its own CSS goes in `kit_styles/1` (one place), its JS in the bundle with
   pure functions exported for `test/js/` (the clock's `ltParts` /
   `faceVars`).

The time widgets made this way: **Clock**, **World clock** (up to six
places, a row each with the day and the lead over the viewer; analog is a
dial per place) and **Countdown** (a `:datetime` setting plus a zone; after
the moment, the time since or a message).

The clock: three views (normal, digital, analog), detail tiers (time →
label → seconds → short date → long date with weekday), an analog dial whose
hands turn by CSS animation from a phase the server writes (`--pk-h/m/s`),
re-phased by `DashboardClockFace` on connect, on waking and at a daylight
saving change; a box too small for a dial shows the digits.

### Slot + placement contracts

A **slot** is a place a dashboard can be shown; a **placement** binds a
dashboard to one, for one audience. Both are the same duck-typed style as
widgets — a module defines a zero-arity function returning plain maps.

`phoenix_kit_dashboard_slots/0`:

| Key | Required | Meaning |
|---|---|---|
| `key` | yes | Globally unique (`"projects.project"`). |
| `name` | yes | Plain-language, shown on the Places screen. |
| `surface` | no | `:module_tab` (a sidebar sub-tab), `:record_tab` (rendered by the owning module inside one record), `:admin_home`. Default `:module_tab`. |
| `parent_tab` | for `:module_tab` | Sidebar tab id to hang under. The URL is this package's; a slot never names one. |
| `slug` | no | Last URL segment (`dashboards/places/<slug>`). Defaults to the key. |
| `module_key` | no | Gates the slot AND its generated tab on that module. |
| `provides` | no | Context kinds supplied at render (`["projects.project"]`). |
| `cardinality` | no | `:one` (default) or `:many` — several dashboards as tabs. |
| `allow_personal`, `chrome`, `icon`, `description`, `priority` | no | Behaviour + presentation. |

`phoenix_kit_dashboard_viewer_context/2` — `(kind, scope) -> id | nil`. Answers
"which one is MINE" for a context kind. Only the module owning the record can
answer it, and a shared role dashboard on a context-free page needs it: slot
context alone cannot give each project manager their own project.

A settings field may declare `context: "<kind>"`, marking it as holding a
context subject. The field still stores a plain id; declaring the kind is what
lets the host offer "the one this page is about" / "mine" and resolve either
into it.

**Resolution** (`Placements.resolve/3`) is personal → role → everyone. Tiers
REPLACE rather than merge, and only one role may win — chosen by an explicit
integer `priority` (lower wins), because a viewer with two matching roles
would otherwise resolve by whatever order the role list came back in.

The **personal** tier is reached through `Web.Personal` ("Make it mine" /
"Use the shared one"), shared by every surface that renders a place so the two
cannot drift. Forking copies the board on screen and places the copy for that
person; it changes nothing anyone else sees. Resetting UNPLACES the copy and
never deletes it — the work stays in the library. `clone/3` therefore strips
`config["slot"]`: a copy is unplaced until someone says otherwise, or one
person ends up with two dashboards claiming one place.

**Binds** (`PhoenixKitDashboards.Binds`) resolve in the HOST, never the widget:
the duck-typed contract forbids requiring widget changes, so the concrete value
is written into the widget's own settings field before render and every
existing widget works untouched. A layout item carries
`"binds" => %{kind => "slot" | "viewer" | %{"pin" => id}}` beside `settings`.
An unresolvable bind renders an explanatory card — never hidden (reads as a
deleted widget, leaves a hole in the grid) and never a fallback record (that is
how one project's numbers reach another's screen).

### Data model

One table, `phoenix_kit_dashboards`: `uuid` (UUIDv7 PK), `title`, `slug`,
`owner_user_uuid` (FK → `phoenix_kit_users`, `ON DELETE CASCADE`), `role_uuid`,
`scope`, `layout` (JSONB array), `config` (JSONB), `is_default`, `position`,
timestamps. `[owner_user_uuid, slug]` is unique; `create/2` auto-uniquifies the
title-derived slug with `-N` suffixes, retrying on a concurrent insert.

- `layout` is read-whole / write-whole. One item is
  `%{"id", "widget_key", "view", "settings", "pixel" => %{fx,fy,fw,fh}, "bp" => %{<layout_id> => %{x,y,w,h,hidden,pos}}}`
  — geometry is embedded per widget so add/remove is atomic. The `"bp"` key name
  is kept for back-compat but is keyed by **layout id**, not a breakpoint.
- `config` holds dashboard-level state: `"type"` (`"grid"` | `"pixel"`, fixed at
  creation), the ordered `"layouts"` list — screen sizes,
  `[%{"id","name","cols","rows","min_width","width"}]` (`Layouts`) — the
  `"sizes"` flag marking that list as sized (a list without it is adopted in
  memory), and `"rev"`.
- `config["rev"]` is a monotonic counter used as an **optimistic lock**: a write
  lands only if `rev` is unchanged (compare-and-swap, so no migration). A losing
  writer gets `{:error, :stale}` and re-syncs instead of clobbering the winner.

### PubSub

`Dashboards.topic(uuid)` = `"phoenix_kit_dashboards:<uuid>"`, subscribed via
`Dashboards.subscribe/1` (which rescues to `{:error, :pubsub_unavailable}` so a
missing PubSub server costs live sync, not the mount). Messages:
`{:dashboard_updated, %Dashboard{}}` and `{:dashboard_deleted, uuid}`.
`PubSubHelper` is used for both directions so cross-module broadcasts land on
the host's PubSub; broadcast failures never crash a mutation.

### Settings & permissions

- Setting `dashboards_enabled` (boolean) — the module gate.
- Permission key `"dashboards"`, declared by `permission_metadata/0` with
  `gettext_backend:`/`gettext_domain:` so the admin matrix renders it
  translated: building and keeping one's own personal dashboards, and opening
  the shared ones. The project extension declares `permission_actions: [:view]`.
- Sub-permission `"dashboards.manage"`: creating, editing (builder and
  settings page) and deleting shared and role dashboards, and the Places
  screen (its tab carries the key). `Web.Helpers.manageable_by?/2` takes the
  scope and is the one rule — a personal dashboard only by its owner, any
  other only by a holder (an Owner always); `can_manage_places?/1` and
  `can_manage_shared?/1` read the same key. Every page checks at mount and
  every write event again; the builder shows a non-holder a shared
  dashboard without edit chrome. `migrate_legacy/0` grants the key once to
  every role that held `dashboards` (flag `dashboards_manage_backfilled`, set
  only after every grant succeeded; the roles' keys are read with the
  module's own query, which raises, because core's
  `get_permissions_for_role/1` reads a failed lookup as "no keys").
- Host config `:phoenix_kit_dashboards, :widget_providers` — extra provider
  modules (see the contract table above).

## Database & migrations

`phoenix_kit_dashboards` (the table) and its `config` column were originally
created by **core's** versioned chain (`V133`/`V139`). Its FUTURE shape is now
owned by this module's own migration chain,
`PhoenixKitDashboards.Migrations` (`migration_module/0`), following the
canonical dual-reader protocol `phoenix_kit_hello_world` documents and
`phoenix_kit_boards`/`phoenix_kit_web_analytics` run in production —
`migrated_version/1` (migration context, via `Ecto.Migration`'s `repo()`, no
rescue) and `migrated_version_runtime/1` (the one `mix phoenix_kit.update`
calls, via `PhoenixKit.RepoHelper.repo()`, rescues to `0` except an invalid
prefix, which re-raises); `up/1` re-reads the version through
`migrated_version/1` before changing anything. The chain version is tracked
as a `pkd_schema:<N>` `COMMENT ON TABLE` marker; a marker-less table, or one
carrying a foreign (non-`pkd_schema:`) comment, reads as version 0. Varchar
widths are sourced from `PhoenixKitDashboards.Schemas.Dashboard.column_widths/0`
— never a second hard-coded number in the migration DDL.

Ownership unfolds in three phases (see the moduledoc for the full account):
**Phase 0** (this V1) is a pure **adoption** — it reproduces core's
V133/V139 shape under core's exact object names (idempotent `CREATE
TABLE IF NOT EXISTS` / `ADD COLUMN IF NOT EXISTS` / guarded `DO $$ ... $$`
constraint blocks), so on every existing install it changes nothing except
stamping the marker; because it changes no shape, core's `ExpectedSchema`
manifest stays accurate and no core release was required to ship it.
**Phase 1** is the first real shape change (a future V2+) — it requires
first adding the altered objects to core's manifest generator's
`@excluded_exact` and regenerating `ExpectedSchema`, then raising this
package's core floor. **Phase 2** is a future core baseline squash that
drops this table from core's own chain entirely — V1's `CREATE TABLE` is
therefore already a fully self-sufficient definition (it calls
`Helpers.ensure_extension!/1` + `Helpers.ensure_uuid_v7_function/1` rather
than assuming core's chain provided them), not merely a shape-matching
no-op for an already-existing table.

**A table-shape change to `phoenix_kit_dashboards` is a new version in this
chain from now on — never a new core migration.** `down/1` NEVER drops the
table or its data, for any target including `0`; rolling this chain back
only unstamps (or re-stamps) the marker. There is deliberately no automated
uninstall path — README.md's "Removing this module" section has the manual
operator SQL. A host picks up a pending version the next time it runs `mix
phoenix_kit.update`, which generates its own
`dashboards_update_v00_to_v01.exs` migration file.

Table-backed schemas use UUIDv7 primary keys and `use PhoenixKit.SchemaPrefix`,
and all DB access goes through `PhoenixKit.RepoHelper.repo/0`.

## Testing

Two levels: **unit** (no database — `test/phoenix_kit_dashboards_test.exs` and
the geometry suites) and **integration** (`:integration`, applied automatically
by `DataCase`/`LiveCase`, needs PostgreSQL). Without a database the integration
tag is excluded and the unit tests still run.

Test database `phoenix_kit_dashboards_test` (`mix test.setup` creates it).
`test/support` is compiled by Mix (`elixirc_paths(:test)`), so
`test/test_helper.exs` requires none of it. The helper checks the database with
one classified connection attempt through core's
`PhoenixKit.TestSupport.PostgresPreflight` (the repo's own credentials and
transport; it prints the reason when it fails), builds the schema with
`PhoenixKit.Migration.ensure_current/2` followed by this module's own
`Migrations.up_statements/2`, starts
`PhoenixKit.PubSub.Manager` + `PhoenixKit.ModuleRegistry`, forces the URL-prefix
cache to `"/"` so `Paths` matches the test router, and starts the test Endpoint
only when the database is available.

Support harness in `test/support/`: `Test.Repo`, `Test.Endpoint`, `Test.Router`
(scoped `/en/admin/dashboards`), `Test.Layouts`, `Test.Hooks` (`:assign_scope`
`on_mount`), `DataCase`, `LiveCase` (`fake_scope/1`, `put_test_scope/2`,
`fixture_dashboard/2`), `Fixtures` (`user_fixture/1` — a real `phoenix_kit_users`
row is required for the owner FK), `ActivityLogAssertions`.

`config/test.exs` honours `PGUSER` / `PGPASSWORD` / `PGHOST` (defaults
`postgres`), `PGDATABASE` and `PGPOOL`. A local Postgres without a `postgres`
role needs `PGUSER=<your role>`, or the suite fails as pool timeouts that look
like flakiness. `PGPOOL` bounds the pool (default
`System.schedulers_online() * 2`, too many connections for a shared instance).

> **Caution:** do not combine `PGDATABASE` (pointing at a shared database) with
> `PHOENIX_KIT_PATH`. `ensure_current/2` would then run that local core's
> migration chain against the shared database, moving the schema for every other
> module pointed at it.

`test/i18n_test.exs` smoke-tests the per-module i18n wiring.

## Feature notes

| Feature | Invariant that must hold | Guide |
|---|---|---|
| Grid + pixel canvas, named layouts, drag/resize hooks | A grid board fills its pane's width (columns divide it) with real 25px rows and grows downward (on a window taller than the size's screenful, `DashboardGridFit` grows the rows up to 45px so the board fills the height); every grid write settles the layout through `Grid.settle/3` (free placement: what a widget lands on moves down, nothing moves up; Tidy up is `Grid.pack_up/2`), and the JS preview runs the same `settle`/`packUp` against the same cases (`test/js/settle_cases.json`); layouts are screen sizes (Computer, iPad, Phone, custom), a viewer's board picks one by its width in CSS, and an unarranged size is derived from Computer (widths scaled, flowed into rows that fill the width: `Dashboards.flow_rows/4`); hooks are enhancement only and both types stay operable with JavaScript off. | [`dev_docs/guides/2026-09-08-layout-model.md`](dev_docs/guides/2026-09-08-layout-model.md) |

## Versioning & releases

SemVer. The version is single-sourced in `mix.exs` (`@version`); `version/0`
reads it at compile time and the behaviour test asserts against
`Mix.Project.config()[:version]`, so nothing else needs bumping.

Release procedure (the steps the maintainer runs):

1. Bump `@version` in `mix.exs`; add a `CHANGELOG.md` entry headed `## x.y.z - YYYY-MM-DD`.
2. `mix precommit` clean.
3. Commit (`"Bump version to x.y.z"`) and push; verify the push landed.
4. `mix hex.publish`.
5. Tag, matching the form of the newest existing tag (`git tag --sort=-creatordate | head -1` shows it), and push the tag.
6. GitHub release via `gh release create` if the repo does those (`gh release list` shows whether it does).

Tags are immutable pointers: never tag before the commit is pushed and the
publish has succeeded.

## Pull requests & commits

- Commit messages start with an action verb (`Add`, `Update`, `Fix`, `Remove`, `Merge`).
- Version bumps and CHANGELOG entries land with the release commit on upstream, not in feature PRs.
- **PR reviews:** `dev_docs/pull_requests/{year}/{pr_number}-{slug}/{AGENT}_REVIEW.md` (`CLAUDE_REVIEW.md` for Claude); `FOLLOW_UP.md` beside it records how each finding was resolved. Severities: `BUG - CRITICAL/HIGH/MEDIUM`, `IMPROVEMENT - HIGH/MEDIUM`, `NITPICK`.
- **Every other review and note** (a release review, a review of direct commits, a handoff, a plan): see "dev_docs" below. `dev_docs/pull_requests/` holds pull requests only.

## dev_docs

Notes for people and agents working on this repository, laid out as in core
(`phoenix_kit`'s `dev_docs/README.md`). `dev_docs/README.md` has the same table
with more words.

| What you are writing | Where it goes |
|---|---|
| A review of one pull request | `dev_docs/pull_requests/{year}/{pr_number}-{slug}/{AGENT}_REVIEW.md` |
| A release review (everything since the last release, before the next) | `dev_docs/release_reviews/{version}/{AGENT}_REVIEW.md` |
| Any other review (direct commits, a batch of merges, a topic, a week) | `dev_docs/reviews/{YYYY-MM-DD}-{topic}/{AGENT}_REVIEW.md` |
| A handoff, or a bug report or spec sent by a host or a module | `dev_docs/handoffs/{YYYY-MM-DD}-{topic}.md` |
| The design of a change | `dev_docs/plans/{YYYY-MM-DD}-{topic}.md` |
| The diagnosis of one bug | `dev_docs/investigations/{YYYY-MM-DD}-{topic}.md` |
| A pattern checked across the codebase | `dev_docs/audits/{YYYY-MM-DD}-{topic}-audit.md` |
| How a part of the module works, for contributors | `dev_docs/guides/{YYYY-MM-DD}-{topic}.md` |

- ⚠️ **`dev_docs/pull_requests/` holds pull requests only.** Every folder in it starts with a real PR number. A review of anything that is not one PR goes to `release_reviews/` or `reviews/`. A review of several PRs at once writes one file per PR there and its summary in `reviews/`.
- **Only `pull_requests/` has a `{year}/` level.** `release_reviews/` is by version (`0.10.0`, bare, like the tags), `reviews/` by the day of the review and a topic (`2026-11-05-direct-commits`).
- **A release review is filed under the version it is for**, not under a date. The folder is made when the first review is written, and is used by every agent reviewing that release.
- **Each agent writes its own file** (`CLAUDE_REVIEW.md`, `CODEX_REVIEW.md`, `GEMINI_REVIEW.md`, …) and never edits another agent's. A second review of the same thing by the same agent is a new section in its own file, or a file with the date in its name (`CODEX_REVIEW_2026-11-21.md`). `FOLLOW_UP.md` in the same folder records how the findings were resolved.
- **A review is written to its file, not only said in the chat.** A review that fixed things names the commits.
- **Nothing is kept directly in `dev_docs/`** except `README.md` (and a `todos.md`, if one is started). A note that fits no folder is a handoff.
- **Moving a document:** `git mv` it, then fix the links to it (`git grep` the old path: reviews, plans, `AGENTS.md`, `CHANGELOG.md`, and comments in `lib/` and `test/`).
- ⚠️ **`dev_docs/` is never published.** The Hex package is `lib priv .formatter.exs mix.exs README.md CHANGELOG.md LICENSE` (`package/0` in `mix.exs`). A document a host application needs goes into `README.md` or the moduledocs, never into `dev_docs/`.

## TODOs

- **Dashboard presets.** Offer one-click presets when creating (or on an empty)
  dashboard: the user picks e.g. "Overview" and gets a ready-made set of widgets
  already placed and configured (an overview preset ≈ projects board + workload
  + deadlines; a personal preset ≈ my-tasks + only-my-projects deadlines + a
  clock). Likely shape: a preset is data — a named list of
  `{widget_key, view, settings, size}` entries laid out by the same first-free
  packing as `add_widget/3` — and modules could contribute presets the same
  duck-typed way they contribute widgets. Not designed yet; unblocked by a
  product decision on which presets ship.
