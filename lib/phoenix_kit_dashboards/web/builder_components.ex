defmodule PhoenixKitDashboards.Web.BuilderComponents do
  @moduledoc """
  Presentational function components + their render-only helpers for the
  dashboard builder — extracted verbatim from `Web.BuilderLive` (review #4) so
  the LiveView keeps the mount/event/refresh logic and this module owns the
  ~900 lines of HEEx. `BuilderLive` `import`s this module, so its `render/1`
  resolves `<.grid>` / `<.catalog_drawer>` / `<.settings_modal>` here.

  No behavior change: the moved helpers call `Lattice.to_int/2` / `Lattice.clamp/3`
  directly (BuilderLive keeps its own `to_i/1`, an unrelated event-param
  rounder for live drag/resize payloads — not a `Lattice` wrapper — avoiding a
  mutual import).
  """
  use PhoenixKitWeb, :html
  use Gettext, backend: PhoenixKitDashboards.Gettext

  import PhoenixKitDashboards.Web.Helpers, only: [translate_catalog: 1]

  alias Phoenix.LiveView.JS
  alias PhoenixKitDashboards.Binds
  alias PhoenixKitDashboards.Dashboards
  alias PhoenixKitDashboards.Lattice
  alias PhoenixKitDashboards.Layout
  alias PhoenixKitDashboards.Layouts
  alias PhoenixKitDashboards.Registry
  alias PhoenixKitDashboards.Schemas.Dashboard
  alias PhoenixKitDashboards.Sizing
  alias PhoenixKitDashboards.Widget

  # Pixel-canvas widget size bounds (px) — sourced from Lattice, matching
  # BuilderLive (the moved render helpers reference these).
  @free_min_px Lattice.free_min_px()
  @free_max_px Lattice.free_max_px()

  # A viewer's empty board: room for the "no widgets yet" hint.
  @spare_rows 8

  # Mode-aware grid. "grid" is explicit cell placement (x/y anchor + w/h span,
  # DashboardGridDrag); "free" is exact-px placement (DashboardFreeDrag,
  # z-order restack).
  attr(:dashboard, :map, required: true)
  attr(:scope, :any, required: true)
  attr(:active_layout, :string, required: true)
  attr(:renaming_layout, :string, default: nil)
  attr(:show_grid_lines, :boolean, required: true)
  attr(:context, :map, default: %{})
  # A viewer who may not change the dashboard (`Helpers.manageable_by?/2`)
  # gets no edit chrome; the events refuse them regardless.
  attr(:readonly, :boolean, default: false)

  def grid(assigns) do
    assigns = assign(assigns, :mode, Dashboard.layout_mode(assigns.dashboard))

    ~H"""
    <div class="flex min-w-0 flex-1 flex-col overflow-hidden">
      <%!-- No loading state: layouts are user-defined, nothing to detect —
      a dashboard opens instantly on its (deep-linked or first) layout. --%>
      <div class="flex min-h-0 flex-1 flex-col">
        <.layout_bar
          :if={@mode == "grid"}
          active_layout={@active_layout}
          renaming_layout={@renaming_layout}
          dashboard={@dashboard}
          show_grid_lines={@show_grid_lines}
          readonly={@readonly}
        />

        <%!-- The empty hint only replaces the PIXEL canvas; a grid dashboard
        always renders its surface (so the Show-grid guides work on an empty
        board and catalog drag-outs have cells to drop onto) with the hint
        floating over it. --%>
        <div
          :if={@dashboard.layout == [] and @mode != "grid"}
          class="pk-empty-hint flex flex-1 flex-col items-center justify-center bg-base-200 text-base-content/40"
        >
          <.icon name="hero-squares-plus" class="w-12 h-12" />
          <p class="mt-2">{gettext("Add widgets from the panel on the right.")}</p>
        </div>

        <.grid_mode
          :if={@mode == "grid"}
          dashboard={@dashboard}
          scope={@scope}
          active_layout={@active_layout}
          show_grid_lines={@show_grid_lines}
          empty={@dashboard.layout == []}
          context={@context}
          readonly={@readonly}
          fill
        />
        <.free_mode
          :if={@dashboard.layout != [] and @mode == "free"}
          dashboard={@dashboard}
          scope={@scope}
          context={@context}
          readonly={@readonly}
        />
      </div>
    </div>
    """
  end

  attr(:active_layout, :string, required: true)
  attr(:renaming_layout, :string, default: nil)
  attr(:dashboard, :map, required: true)
  attr(:show_grid_lines, :boolean, required: true)
  attr(:readonly, :boolean, default: false)

  # The layout tab strip: [Layout 1] [Layout 2] [+], an actions dropdown on the
  # ACTIVE tab (rename / delete — no nested buttons inside tabs, per a11y), and
  # the per-layout Columns/Rows + Show-grid controls on the right. Renaming
  # swaps the tab for an inline input (Enter commits, Esc/blur cancels).
  def layout_bar(assigns) do
    entries = Dashboards.layouts(assigns.dashboard)
    entry = Enum.find(entries, hd(entries), &(&1["id"] == assigns.active_layout))
    source_id = Layouts.source_id(assigns.dashboard, entry["id"])

    assigns =
      assign(assigns,
        entries: entries,
        entry: entry,
        source: source_id && Enum.find(entries, &(&1["id"] == source_id))
      )

    ~H"""
    <div class="flex items-center gap-2 border-b border-base-300 bg-base-100 px-4 py-1.5">
      <%!-- overflow-y-hidden: overflow-x-auto forces the OTHER axis to compute
      as auto too, so daisyUI's .btn:active 0.5px press-shift would otherwise
      pop a scrollbar for as long as a tab is held down. --%>
      <div
        role="tablist"
        aria-label={gettext("Dashboard layouts")}
        class="flex min-w-0 flex-nowrap items-center gap-1 overflow-x-auto overflow-y-hidden"
      >
        <%= for entry <- @entries do %>
          <form
            :if={@renaming_layout == entry["id"]}
            phx-submit="rename_layout"
            phx-value-id={entry["id"]}
            class="shrink-0"
          >
            <input
              type="text"
              name="name"
              value={entry["name"]}
              maxlength="60"
              class="input input-xs w-36"
              autofocus
              phx-keydown="cancel_rename_layout"
              phx-key="escape"
              phx-blur="cancel_rename_layout"
            />
          </form>
          <button
            :if={@renaming_layout != entry["id"]}
            type="button"
            role="tab"
            aria-selected={to_string(@active_layout == entry["id"])}
            phx-click="set_layout"
            phx-value-id={entry["id"]}
            class={[
              "btn btn-xs max-w-40 shrink-0",
              if(@active_layout == entry["id"], do: "btn-primary", else: "btn-ghost")
            ]}
            title={layout_title(entry)}
          >
            <.icon name={layout_icon(entry)} class="h-3.5 w-3.5 shrink-0" />
            <span class="truncate">{layout_label(entry)}</span>
          </button>
        <% end %>

        <button
          :if={not @readonly}
          type="button"
          phx-click="add_layout"
          class="btn btn-ghost btn-xs btn-square shrink-0"
          title={gettext("Add a size, such as a wall TV (copies the current one)")}
          aria-label={gettext("Add a size")}
        >
          <.icon name="hero-plus" class="w-3.5 h-3.5" />
        </button>
      </div>

      <%!-- Settings for the ACTIVE layout: rename/delete plus its grid size
      and the Fit-screen action — dimension controls live here, out of the
      bar (they're a deliberate per-layout setting, not a view control). --%>
      <%!-- START-aligned, not end: this gear sits at the LEFT of the bar, just
      after the layout tabs, so an end-aligned panel extends its full width
      leftward — off the pane and under the admin sidebar. --%>
      <div :if={not @readonly} class="dropdown flex shrink-0">
        <button
          type="button"
          tabindex="0"
          class="btn btn-ghost btn-xs btn-square"
          title={gettext("Layout settings")}
          aria-label={gettext("Layout settings")}
        >
          <.icon name="hero-cog-6-tooth" class="w-4 h-4" />
        </button>
        <div tabindex="0" class="dropdown-content z-30 w-64 rounded-box bg-base-100 p-2 shadow-lg">
          <ul class="menu p-0">
            <li>
              <button type="button" phx-click="start_rename_layout" phx-value-id={@active_layout}>
                <.icon name="hero-pencil" class="w-3.5 h-3.5" />
                {gettext("Rename")}
              </button>
            </li>
            <li :if={length(@entries) > 1}>
              <button
                type="button"
                phx-click="delete_layout"
                phx-value-id={@active_layout}
                data-confirm={
                  gettext("Delete this layout? Its placements are removed; the widgets stay available in the other layouts."
                  )
                }
                class="text-error"
              >
                <.icon name="hero-trash" class="w-3.5 h-3.5" />
                {gettext("Delete")}
              </button>
            </li>
          </ul>

          <div class="divider my-1"></div>

          <%!-- The board fills the width (columns divide it); its height is
          the size's rows, 25px each — the editor's board stays that tall
          while you work and only a widget already lower makes it taller. --%>
          <form id="grid-dims" phx-change="set_dims" class="grid grid-cols-2 gap-x-2 gap-y-1 px-1">
            <label class="text-xs font-medium text-base-content/50" for="grid-dims-cols">
              {gettext("Columns")}
            </label>
            <label class="text-xs font-medium text-base-content/50" for="grid-dims-rows">
              {gettext("Rows")}
            </label>
            <input
              id="grid-dims-cols"
              type="number"
              name="cols"
              value={Dashboards.grid_cols(@dashboard, @active_layout)}
              min={Lattice.min_dim()}
              max={Lattice.max_dim()}
              class="input input-sm w-full text-center tabular-nums"
            />
            <input
              id="grid-dims-rows"
              type="number"
              name="rows"
              value={Dashboards.grid_rows(@dashboard, @active_layout)}
              min={Lattice.min_dim()}
              max={Lattice.max_dim()}
              class="input input-sm w-full text-center tabular-nums"
            />
          </form>
          <p class="px-1 pt-1.5 text-xs text-base-content/50">
            {gettext(
              "The board always fills the width; more columns give finer steps for placing widgets. Each row is 25px; the board is that tall while you edit."
            )}
          </p>

          <div class="divider my-1"></div>

          <div class="px-1 pb-1.5 text-xs font-medium text-base-content/50">
            {gettext("Screens")}
          </div>
          <form id="grid-screen" phx-change="set_screen" class="flex flex-col gap-2 px-1">
            <label class="flex cursor-pointer items-center gap-2 text-sm">
              <input
                type="checkbox"
                name="auto"
                value="true"
                class="checkbox checkbox-xs"
                checked={is_integer(@entry["min_width"])}
              />
              {gettext("Show automatically")}
            </label>
            <label :if={is_integer(@entry["min_width"])} class="flex items-center gap-2 text-sm">
              <span class="grow">{gettext("on screens from")}</span>
              <input
                type="number"
                name="min_width"
                value={@entry["min_width"]}
                min="0"
                max="10000"
                step="10"
                class="input input-sm w-20 text-center tabular-nums"
              /> px
            </label>
            <label class="flex items-center gap-2 text-sm">
              <span class="grow">{gettext("Preview width")}</span>
              <input
                type="number"
                name="width"
                value={@entry["width"]}
                min="0"
                max="10000"
                step="10"
                placeholder={gettext("full")}
                class="input input-sm w-20 text-center tabular-nums"
              /> px
            </label>
          </form>
          <p class="px-1 pt-1.5 text-xs text-base-content/50">
            {gettext(
              "Each screen gets the widest size that fits it. A size not shown automatically appears only when someone picks it or opens its link."
            )}
          </p>

          <ul :if={@source} class="menu mt-1 p-0">
            <li>
              <button
                type="button"
                phx-click="reset_layout"
                data-confirm={
                  gettext("Replace this size's arrangement with one made from %{name}?",
                    name: layout_label(@source)
                  )
                }
              >
                <.icon name="hero-arrow-path" class="w-3.5 h-3.5" />
                {gettext("Reset from %{name}", name: layout_label(@source))}
              </button>
            </li>
          </ul>
        </div>
      </div>

      <button
        :if={not @readonly}
        type="button"
        phx-click="tidy_layout"
        class="btn btn-ghost btn-xs shrink-0"
        title={gettext("Move every widget up as far as it goes, closing the gaps")}
      >
        <.icon name="hero-bars-arrow-up" class="w-3.5 h-3.5" />
        {gettext("Tidy up")}
      </button>

      <div class="ml-auto flex items-center gap-3">
        <label class="flex cursor-pointer items-center gap-1.5">
          <span class="text-xs font-medium text-base-content/50">
            {gettext("Show grid")}
          </span>
          <input
            type="checkbox"
            class="toggle toggle-xs"
            phx-click="toggle_grid_lines"
            checked={@show_grid_lines}
          />
        </label>
      </div>
    </div>
    """
  end

  # Grid mode — the active layout as a board that FILLS THE PANE'S WIDTH: the
  # layout's columns divide the width, every row is a real `Lattice.cell/0`
  # (25px) and the board grows downward, so the page (or the builder pane)
  # scrolls instead of the board shrinking. A widget's `size` is therefore
  # true in rows: `h` rows are `h * 25`px on every screen. Below a phone
  # width (a container query on the board) it becomes ONE column in reading
  # order, each widget keeping its height. Editable through the drag hook
  # (`DashboardGridDrag`: push + compact, the same `Grid.settle/3` steps as
  # the server), the corner resize, or the Settings modal inputs.
  #
  # Max's boss, 2026-12-01, on the old fixed-screen artboard: it "looked like
  # there was lots of space around it" (it floated at natural size, or shrank
  # with its text cut mid-row) — "a bunch of little things all over the place".
  attr(:dashboard, :map, required: true)
  attr(:scope, :any, required: true)
  attr(:active_layout, :string, required: true)
  attr(:show_grid_lines, :boolean, required: true)
  attr(:empty, :boolean, default: false)
  # readonly renders the same board with NO edit affordances (no drag/resize
  # hooks, no card chrome, no spare rows) — the placed and project-tab
  # viewers. id_prefix keeps the DOM ids unique when the board renders
  # inside another page.
  attr(:readonly, :boolean, default: false)
  # The builder's pane is viewport-bounded: there the board fills it and
  # scrolls inside it, whether editable or read-only. Elsewhere (the placed
  # surfaces, the project tab) the board grows with the page.
  attr(:fill, :boolean, default: false)
  attr(:id_prefix, :string, default: "")
  attr(:context, :map, default: %{})

  def grid_mode(%{active_layout: "auto"} = assigns), do: auto_grid(assigns)

  def grid_mode(assigns) do
    entry =
      Dashboards.get_layout(assigns.dashboard, assigns.active_layout) ||
        Layouts.default_layout()

    items = Dashboards.resolve_items(assigns.dashboard, assigns.active_layout)

    extent =
      items
      |> Enum.map(fn {_i, p} -> p["y"] + max(Lattice.to_int(p["h"], 1), 1) end)
      |> Enum.max(fn -> 0 end)

    # Edit mode shows the size's own height (its `rows`: a screenful, 25px
    # each) and keeps it while you drag — it grows only if widgets already
    # reach lower (Max, 2026-12-13: the board grew under every low drop). A
    # viewer gets exactly the widgets.
    rows_shown =
      cond do
        not assigns.readonly -> max(entry["rows"] || 30, extent)
        # Room for the "no widgets yet" hint.
        extent == 0 -> @spare_rows
        true -> extent
      end

    assigns =
      assign(assigns,
        items: items,
        cols: entry["cols"],
        rows_shown: rows_shown,
        # A screenful: the board's rows grow (never shrink) until this many
        # fill the window's height (`DashboardGridFit`).
        fit_rows: max(entry["rows"] || 30, extent),
        layout_name: layout_label(entry),
        # The builder shows a size at its own width (Phone at 390px), so what
        # is arranged there is what a phone shows.
        preview_width: entry["width"]
      )

    ~H"""
    <div class={["flex flex-col", (@fill or not @readonly) && "min-h-0 flex-1"]}>
      <%!-- overflow-y-auto always: a pane with a bounded height (the builder,
      or any pane in fullscreen) scrolls; an unbounded one just grows. --%>
      <div
        id={"#{@id_prefix}dashboard-grid-fit"}
        phx-hook="DashboardGridFit"
        data-fit-rows={!@preview_width && @fit_rows}
        class={[
          "pk-board-pane relative overflow-y-auto",
          (@fill or not @readonly) && "flex-1",
          not @readonly && "bg-base-200 p-3"
        ]}
      >
        <%!-- Empty-board hint floats over the surface; pointer-events-none so
        catalog drops land on the cells underneath. --%>
        <div
          :if={@empty}
          class="pk-empty-hint pointer-events-none absolute inset-0 z-10 flex flex-col items-center justify-center text-base-content/40"
        >
          <.icon name="hero-squares-plus" class="w-12 h-12" />
          <%!-- Readonly (the project-tab viewer) has no catalog panel to point
          at — the hint has to state the fact, not give an instruction the
          viewer cannot follow. --%>
          <p class="mt-2">
            {if @readonly,
              do: gettext("This dashboard has no widgets yet."),
              else: gettext("Add widgets from the panel on the right.")}
          </p>
        </div>
        <%!-- The widget components' CSS (frame, live time, the clock). --%>
        <PhoenixKitDashboards.Components.kit_styles />
        <div
          class={[
            "pk-board mx-auto [container-name:pkboard] [container-type:inline-size]",
            not @readonly && "rounded-lg bg-base-100 shadow-sm ring-1 ring-base-content/15"
          ]}
          style={@preview_width && "max-width: #{@preview_width}px;"}
        >
          <div
            id={"#{@id_prefix}dashboard-grid"}
            phx-hook={!@readonly && "DashboardGridDrag"}
            data-cols={@cols}
            data-max-rows={@rows_shown}
            data-row-px={Lattice.cell()}
            class="pk-grid relative grid w-full content-start"
            style={grid_style(@cols, @rows_shown, @show_grid_lines and not @readonly)}
          >
            <.widget_card
              :for={{inst, placement} <- @items}
              inst={inst}
              placement={placement}
              scope={@scope}
              mode="grid"
              active_layout={@active_layout}
              cols={@cols}
              readonly={@readonly}
              id_prefix={@id_prefix}
              context={@context}
            />
          </div>
        </div>
        <div
          :if={not @readonly}
          class="pk-grid-caption pointer-events-none pt-1 text-center font-mono text-[11px] tracking-wide text-base-content/50"
        >
          {@layout_name} · {ngettext("%{count} column", "%{count} columns", @cols)} · {gettext(
            "a widget stays where you drop it; what it lands on moves down"
          )}
        </div>
        <script nonce={PhoenixKitDashboards.Web.CSP.nonce(:script)}>
          <%= Phoenix.HTML.raw(fit_now_js()) %>
        </script>
      </div>
    </div>
    """
  end

  # A viewer's board in "auto": every size's arrangement at once, and the
  # BROWSER shows the one that fits — a container query on the board's own
  # width picks the widest size whose `min_width` it reaches. Each card
  # carries its cell on every size as CSS variables (`--pk-c<i>` column,
  # `--pk-r<i>` row, `--pk-d<i>` hidden); the rules below choose `<i>`. So
  # the board opens instantly with no detection, follows a resized window or
  # a turned iPad live, and works without JavaScript. The DOM (and so the
  # reading order of assistive tech) follows the narrowest size.
  defp auto_grid(assigns) do
    dashboard = assigns.dashboard

    sizes =
      case Layouts.auto_layouts(dashboard) do
        [] -> [hd(Dashboards.layouts(dashboard))]
        autos -> autos
      end

    cells =
      Enum.map(sizes, fn size ->
        dashboard
        |> Dashboards.resolve_items(size["id"])
        |> Map.new(fn {i, p} -> {i["id"], p} end)
      end)

    # The DOM follows the narrowest size (the reading order of a phone and of
    # assistive tech); each widget is drawn with the first size's placement
    # (its view and size) — the same one the refresh loop sends.
    [base_id | _] = Enum.map(sizes, & &1["id"])
    lead_id = Layouts.render_layout_id(dashboard, "auto")

    lead =
      dashboard |> Dashboards.resolve_items(lead_id) |> Map.new(fn {i, p} -> {i["id"], p} end)

    items =
      dashboard
      |> Dashboards.resolve_items(base_id)
      |> Enum.map(fn {inst, p} -> {inst, Map.get(lead, inst["id"], p)} end)

    grid_id = "#{assigns.id_prefix}dashboard-grid"

    vars =
      Map.new(items, fn {inst, _p} ->
        {inst["id"],
         cells
         |> Enum.with_index()
         |> Enum.map_join(" ", fn {by_id, i} -> auto_cell_vars(by_id[inst["id"]], i) end)}
      end)

    assigns =
      assign(assigns,
        items: items,
        vars: vars,
        grid_id: grid_id,
        base_id: lead_id,
        fit_sizes:
          sizes
          |> Enum.zip(cells)
          |> Enum.map_join(",", fn {size, by_id} ->
            extent =
              by_id
              |> Map.values()
              |> Enum.map(&(&1["y"] + max(Lattice.to_int(&1["h"], 1), 1)))
              |> Enum.max(fn -> 0 end)

            "#{size["min_width"] || 0}:#{max(size["rows"] || 30, extent)}"
          end),
        css: auto_css(grid_id, sizes)
      )

    ~H"""
    <div class={["flex flex-col", @fill && "min-h-0 flex-1"]}>
      <div
        id={"#{@id_prefix}dashboard-grid-fit"}
        phx-hook="DashboardGridFit"
        data-fit-sizes={@fit_sizes}
        class={["pk-board-pane relative overflow-y-auto", @fill && "flex-1"]}
      >
        <div
          :if={@empty}
          class="pk-empty-hint pointer-events-none absolute inset-0 z-10 flex flex-col items-center justify-center text-base-content/40"
        >
          <.icon name="hero-squares-plus" class="w-12 h-12" />
          <p class="mt-2">{gettext("This dashboard has no widgets yet.")}</p>
        </div>
        <style nonce={PhoenixKitDashboards.Web.CSP.nonce(:style)}>
          <%= Phoenix.HTML.raw(@css) %>
        </style>
        <PhoenixKitDashboards.Components.kit_styles />
        <div class="pk-board [container-name:pkboard] [container-type:inline-size]">
          <div
            id={@grid_id}
            data-row-px={Lattice.cell()}
            class="pk-grid relative grid w-full content-start"
            style={"grid-auto-rows: var(--pk-row, #{Lattice.cell()}px);#{if @empty, do: " min-height: #{8 * Lattice.cell()}px;"}"}
          >
            <.widget_card
              :for={{inst, placement} <- @items}
              inst={inst}
              placement={Map.put(placement, "hidden", false)}
              scope={@scope}
              mode="grid"
              active_layout={@base_id}
              readonly
              id_prefix={@id_prefix}
              context={@context}
              auto_vars={@vars[inst["id"]]}
            />
          </div>
        </div>
        <%!-- First paint: size the rows now, not after the live connection
        (Max, 2026-12-22: the board opened squished, then stretched a second
        or two later). `DashboardGridFit` does the same from then on;
        morphdom never runs this tag again. --%>
        <script nonce={PhoenixKitDashboards.Web.CSP.nonce(:script)}>
          <%= Phoenix.HTML.raw(fit_now_js()) %>
        </script>
      </div>
    </div>
    """
  end

  defp auto_cell_vars(nil, i), do: "--pk-d#{i}: none;"

  defp auto_cell_vars(p, i) do
    w = max(Lattice.to_int(p["w"], 1), 1)
    h = max(Lattice.to_int(p["h"], 1), 1)
    hidden = if p["hidden"] == true, do: " --pk-d#{i}: none;", else: ""

    "--pk-c#{i}: #{p["x"] + 1} / span #{w}; --pk-r#{i}: #{p["y"] + 1} / span #{h};" <> hidden
  end

  # The narrowest size applies below every breakpoint; each wider one from
  # its own `min_width` up (later rules win).
  @doc false
  def auto_css(grid_id, sizes) do
    sizes
    |> Enum.with_index()
    |> Enum.map_join("\n", fn {size, i} ->
      rules =
        "##{grid_id} { grid-template-columns: repeat(#{size["cols"]}, minmax(0, 1fr)); } " <>
          "##{grid_id} > .sortable-item { grid-column: var(--pk-c#{i}); " <>
          "grid-row: var(--pk-r#{i}); display: var(--pk-d#{i}, flex); }"

      if i == 0,
        do: rules,
        else: "@container pkboard (min-width: #{size["min_width"]}px) { #{rules} }"
    end)
  end

  # A size's name, translated when it is one of the defaults.
  @doc false
  def layout_label(%{"name" => "Computer"}), do: gettext("Computer")
  def layout_label(%{"name" => "iPad"}), do: gettext("iPad")
  def layout_label(%{"name" => "Phone"}), do: gettext("Phone")
  def layout_label(%{"name" => name}), do: name

  defp layout_icon(%{"id" => "l1"}), do: "hero-computer-desktop"
  defp layout_icon(%{"id" => "tablet"}), do: "hero-device-tablet"
  defp layout_icon(%{"id" => "phone"}), do: "hero-device-phone-mobile"
  defp layout_icon(_entry), do: "hero-tv"

  defp layout_title(entry) do
    cols = ngettext("%{count} column", "%{count} columns", entry["cols"])

    screen =
      case entry["min_width"] do
        0 -> gettext("shown on the narrowest screens")
        n when is_integer(n) -> gettext("shown on screens from %{px}px", px: n)
        nil -> gettext("shown only when chosen")
      end

    "#{layout_label(entry)} · #{cols} · #{screen}"
  end

  # The first-paint twin of `DashboardGridFit.fit/0` (the bundle loads only
  # once the page is live): from its own pane, size the rows before the
  # browser paints. Same rule: grow from 25px up to 45px until the size's
  # screenful fills the window; never shrink.
  @doc false
  def fit_now_js do
    """
    (function(p){try{var g=p&&p.querySelector('.pk-grid');if(!g)return;var b=p.querySelector('.pk-board');    var r=parseInt(p.getAttribute('data-fit-rows'),10);var z=p.getAttribute('data-fit-sizes');    if(z){var w=b?b.offsetWidth:0;z.split(',').forEach(function(x,i){var q=x.split(':');    if(i===0||w>=(parseInt(q[0],10)||0))r=parseInt(q[1],10)||0;});}    if(!r)return;var a=innerHeight-g.getBoundingClientRect().top-p.scrollTop-(parseFloat(getComputedStyle(p).paddingBottom)||0)-12;    var px=Math.max(25,Math.min(45,Math.floor(a/r)));if(!(px>0))return;    p.style.setProperty('--pk-row',px+'px');g.setAttribute('data-row-px',String(px));}catch(e){}})(document.currentScript&&document.currentScript.parentElement);
    """
  end

  # The board's column template and real-px rows, plus (optionally) the cell
  # guides as a CSS background — zero extra DOM.
  defp grid_style(cols, rows, show_grid_lines) do
    row = Lattice.cell()

    base =
      "grid-template-columns: repeat(#{cols}, minmax(0, 1fr)); " <>
        "grid-template-rows: repeat(#{rows}, var(--pk-row, #{row}px)); grid-auto-rows: var(--pk-row, #{row}px);"

    if show_grid_lines do
      # A dot at each cell corner, not hairlines — at this pitch full lines
      # read as graph paper; dots stay calm.
      dot = "color-mix(in oklab, var(--color-base-content) 14%, transparent)"

      base <>
        " background-image: radial-gradient(circle at 1px 1px, #{dot} 1px, transparent 1.4px);" <>
        " background-size: calc(100% / #{cols}) var(--pk-row, #{row}px);"
    else
      base
    end
  end

  # Free/pixel mode — exact-px placement on a scrollable canvas, fit-scaled to
  # the available width. No Layout bar (a pixel canvas has no named layouts).
  attr(:dashboard, :map, required: true)
  attr(:scope, :any, required: true)
  attr(:readonly, :boolean, default: false)
  attr(:id_prefix, :string, default: "")
  attr(:context, :map, default: %{})

  def free_mode(assigns) do
    {cw, ch} = free_canvas_dims(assigns.dashboard.layout)
    assigns = assign(assigns, cw: cw, ch: ch)

    ~H"""
    <div class="relative flex min-h-0 flex-1 flex-col">
      <%!-- No padding and no canvas frame: the canvas fills the pane edge-to-edge
      (DashboardFreeFit also grows its height to at least the pane's), so there
      is no visible gap around it. --%>
      <div
        id={"#{@id_prefix}dashboard-free-fit"}
        phx-hook="DashboardFreeFit"
        class="relative flex-1 overflow-auto bg-base-200"
        style="scrollbar-gutter: stable;"
      >
      <%!-- The spacer carries the scaled dimensions so the area scrolls; the
      canvas is scaled in place (transform) by DashboardFreeFit to fill the
      width. It starts hidden so the pre-fit (unscaled) frame never flashes —
      the fit is one synchronous measure on mount, so there is NO loading
      state (same as grid mode). Without JS a pure-CSS delayed animation
      reveals it (a <noscript> style would leak: morphdom livens noscript
      children when the LV patches after connect). --%>
      <style nonce={PhoenixKitDashboards.Web.CSP.nonce(:style)}>
        @keyframes pk-canvas-reveal {
          to {
            opacity: 1;
          }
        }
      </style>
      <PhoenixKitDashboards.Components.kit_styles />
      <div class="pk-free-spacer relative" style={"width: #{@cw}px; height: #{@ch}px;"}>
        <div
          id={"#{@id_prefix}dashboard-free-grid"}
          phx-hook={!@readonly && "DashboardFreeDrag"}
          class="pk-free-canvas absolute left-0 top-0"
          style={"width: #{@cw}px; height: #{@ch}px; transform-origin: top left; opacity: 0; animation: pk-canvas-reveal 0s 2.5s forwards;"}
          data-logical-width={@cw}
          data-logical-height={@ch}
        >
          <.widget_card
            :for={inst <- @dashboard.layout}
            inst={inst}
            scope={@scope}
            mode="free"
            readonly={@readonly}
            id_prefix={@id_prefix}
            context={@context}
          />
        </div>
      </div>
    </div>
    </div>
    """
  end

  # One placed widget: a framed card with mode-appropriate controls + its body.
  attr(:inst, :map, required: true)
  attr(:scope, :any, required: true)
  attr(:mode, :string, required: true)
  attr(:placement, :map, default: nil)
  attr(:active_layout, :string, default: nil)
  attr(:cols, :integer, default: nil)
  attr(:readonly, :boolean, default: false)
  attr(:id_prefix, :string, default: "")
  attr(:context, :map, default: %{})
  # A viewer's "auto" board: the card's cell on every size, as CSS variables.
  attr(:auto_vars, :string, default: nil)

  def widget_card(assigns) do
    widget = Registry.get(assigns.inst["widget_key"])

    assigns =
      assigns
      |> assign(:limits, card_limits(assigns))
      |> assign(:hidden?, assigns.mode == "grid" and (assigns.placement || %{})["hidden"] == true)
      |> assign(:views, (widget && widget.views) || [])
      |> assign(:view_name, current_view_name(widget, assigns.inst, assigns.placement))

    ~H"""
    <div
      id={"#{@id_prefix}pk-w-#{@inst["id"]}"}
      phx-hook={!@readonly && "DashboardResize"}
      class={[
        "sortable-item group/widget relative flex flex-col overflow-hidden rounded-lg border shadow-sm",
        # Editing: the whole card is the drag handle for a mouse (the drag
        # hooks ignore presses on links, buttons and fields inside it). Not
        # `touch-none`: a finger on a card still scrolls the pane; on a touch
        # screen the pill below (always shown there) is what drags.
        not @readonly && [grip_class(@mode), "cursor-grab"],
        # The lattice is gapless — this margin IS the visual gap between cards.
        @mode == "grid" && "m-[2px]",
        if(@hidden?,
          do: "border-dashed border-base-300 bg-base-100/40 opacity-50",
          else: "border-base-300 bg-base-100"
        )
      ]}
      data-id={@inst["id"]}
      data-free={to_string(@mode == "free")}
      data-x={@mode == "grid" && (@placement || %{})["x"]}
      data-y={@mode == "grid" && (@placement || %{})["y"]}
      data-w={@limits.w}
      data-h={@limits.h}
      data-min-w={@limits.min_w}
      data-max-w={@limits.max_w}
      data-min-h={@limits.min_h}
      data-max-h={@limits.max_h}
      style={
        cond do
          @mode == "free" -> free_placement_style(@inst)
          @auto_vars -> @auto_vars <> " --pk-h: #{@limits.h};"
          true -> grid_area_style(@placement)
        end
      }
    >
      <%!-- Editing: a small pill of controls in the top-right corner, shown
      on hover or keyboard focus (always on a touch screen). It sits OVER the
      widget, so the widget gets the card's full height while editing too —
      the same box it has when viewed, so a list that fits in one fits in the
      other — and it never covers the widget's title. The card itself is the
      drag handle; the grip here is the visible cue. Readonly (the placed
      surfaces and the project-tab viewer) has no pill and no resize grip. --%>
      <div
        :if={not @readonly}
        class={[
          "pk-widget-chrome absolute right-1 top-1 z-20 flex touch-none select-none items-center gap-0.5",
          "rounded-md border border-base-300 bg-base-100/95 px-0.5 shadow-sm backdrop-blur-sm",
          "opacity-0 transition-opacity group-hover/widget:opacity-100 focus-within:opacity-100 [@media(hover:none)]:opacity-100"
        ]}
      >
        <span class="px-0.5 text-base-content/40" aria-hidden="true" title={grip_title(@mode)}>
          <.icon name="hero-arrows-pointing-out" class="w-3.5 h-3.5" />
        </span>

        <div class="flex items-center gap-0.5">
          <%!-- Pixel widgets may overlap; front/back makes the stacking deliberate. --%>
          <button
            :if={@mode == "free"}
            type="button"
            phx-click="restack_widget"
            phx-value-id={@inst["id"]}
            phx-value-dir="front"
            class="btn btn-ghost btn-xs btn-square"
            title={gettext("Bring to front")}
          >
            <.icon name="hero-chevron-double-up" class="w-3.5 h-3.5" />
          </button>
          <button
            :if={@mode == "free"}
            type="button"
            phx-click="restack_widget"
            phx-value-id={@inst["id"]}
            phx-value-dir="back"
            class="btn btn-ghost btn-xs btn-square"
            title={gettext("Send to back")}
          >
            <.icon name="hero-chevron-double-down" class="w-3.5 h-3.5" />
          </button>
          <%!-- View modes are user-chosen (never size-switched): cycle through
          the widget's declared views right from the toolbar. --%>
          <button
            :if={@views != []}
            type="button"
            phx-click="cycle_view"
            phx-value-id={@inst["id"]}
            class="btn btn-ghost btn-xs btn-square"
            title={"#{gettext("View")}: #{@view_name} — #{gettext("click to cycle")}"}
          >
            <.icon name="hero-eye" class="w-3.5 h-3.5" />
          </button>
          <button
            type="button"
            phx-click="open_settings"
            phx-value-id={@inst["id"]}
            class="btn btn-ghost btn-xs btn-square"
            title={gettext("Settings")}
          >
            <.icon name="hero-cog-6-tooth" class="w-3.5 h-3.5" />
          </button>
          <button
            type="button"
            phx-click="remove_widget"
            phx-value-id={@inst["id"]}
            phx-disable-with="…"
            data-confirm={gettext("Remove this widget?")}
            class="btn btn-ghost btn-xs btn-square text-error"
            title={gettext("Remove")}
          >
            <.icon name="hero-x-mark" class="w-3.5 h-3.5" />
          </button>
        </div>
      </div>
      <div class={[
        "min-h-0 flex-1",
        # No scroll inside a grid card: its box is a true `h * 25`px, and the
        # content fits (or clips) to it; only pixel-canvas cards keep scroll
        # as the escape hatch.
        if(@mode == "grid", do: "overflow-hidden", else: "overflow-auto")
      ]}>
        <.widget_body inst={@inst} scope={@scope} placement={@placement} context={@context} />
      </div>
      <span
        :if={not @readonly}
        class="pk-resize-handle absolute bottom-0 right-0 h-4 w-4 cursor-nwse-resize touch-none opacity-0 transition-opacity group-hover/widget:opacity-100"
        title={gettext("Drag to resize")}
      >
        <svg viewBox="0 0 10 10" class="h-full w-full text-base-content/40" aria-hidden="true">
          <path d="M9 1v8H1" fill="none" stroke="currentColor" stroke-width="1.2" />
          <path d="M9 5v4H5" fill="none" stroke="currentColor" stroke-width="1.2" />
        </svg>
      </span>
    </div>
    """
  end

  defp current_view_name(nil, _inst, _placement), do: ""

  defp current_view_name(widget, inst, placement) do
    key = (placement || %{})["view"] || inst["view"] || Widget.default_view(widget)

    case Enum.find(widget.views, &(&1.key == key)) do
      %{name: name} -> translate_catalog(name)
      _ -> key || ""
    end
  end

  # Resize bounds fed to the DashboardResize hook (as data-*). Grid: the resolved
  # placement span + the widget type's min/max clamped to the active layout's
  # columns. Pixel: the default-layout_id span (unused by the pixel resize, which uses px).
  defp card_limits(%{mode: "grid", inst: inst, placement: placement, cols: cols} = assigns) do
    {min, max} = Sizing.bounds(inst, assigns.active_layout)
    cols = cols || 12
    p = placement || %{}

    %{
      w: p["w"] |> Lattice.to_int(4),
      h: p["h"] |> Lattice.to_int(2),
      # Both bounds clamp to the layout's columns — a widget whose global min_w
      # exceeds them (legal, the cap is the largest layout) must not hand the
      # resize hook min > max, or the client would snap to a span the server
      # then rejects down to the column count.
      min_w: min(min.w, cols),
      max_w: min(max.w, cols),
      min_h: min.h,
      max_h: max.h
    }
  end

  defp card_limits(%{inst: inst}), do: size_limits(inst)

  # Span limits for an instance on a layout, clamped to that layout's column
  # count — the settings modal passes the active layout (and its
  # dashboard-resolved column count) so its W input allows a full row there. The
  # default layout_id is only reached from the pixel-mode fallback above, where
  # grid placement is inert: no layout has that id, so Layout.placement/2 falls
  # back to the widget's legacy flat span (pixel resize uses px, not these).
  defp size_limits(inst, layout_id \\ "_pixel_fallback", cols \\ nil) do
    cols = cols || 12
    p = Layout.placement(inst, layout_id)
    w = p["w"] |> Lattice.to_int(4) |> Lattice.clamp(1, cols)
    h = p["h"] |> Lattice.to_int(2) |> max(1)
    {min, max} = Sizing.bounds(inst, layout_id)

    %{w: w, h: h, min_w: min(min.w, cols), max_w: min(max.w, cols), min_h: min.h, max_h: max.h}
  end

  # Grid mode: explicit cell placement — `x`/`y` (0-based, from the resolved
  # placement, which always carries them) anchor the card, spanning `w`×`h`.
  # Span-only fallback (auto flow) kept for a defensive nil placement.
  defp grid_area_style(placement) do
    p = placement || %{}
    w = p["w"] |> Lattice.to_int(4) |> max(1)
    h = p["h"] |> Lattice.to_int(2) |> max(1)

    case {p["x"], p["y"]} do
      {x, y} when is_integer(x) and is_integer(y) ->
        "grid-column: #{x + 1} / span #{w}; grid-row: #{y + 1} / span #{h}; --pk-h: #{h};"

      _ ->
        "grid-column: span #{w}; grid-row: span #{h}; --pk-h: #{h};"
    end
  end

  # Grid mode drags via this module's DashboardGridDrag hook (.pk-drag-handle);
  # free mode drags via its DashboardFreeDrag hook (.pk-free-handle).
  defp grip_class("free"), do: "pk-free-handle"
  defp grip_class(_grid), do: "pk-drag-handle"

  defp grip_title(_mode), do: gettext("Drag to move")

  # Free/pixel canvas: absolute px placement — no grid, no snap. `z` orders
  # deliberately-overlapping widgets (restack_widget).
  defp free_placement_style(inst) do
    {fx, fy, fw, fh} = free_geometry(inst)
    z = Layout.pixel(inst)["z"] |> Lattice.to_int(0)

    "position: absolute; left: #{fx}px; top: #{fy}px; width: #{fw}px; height: #{fh}px; z-index: #{z};"
  end

  # A widget's free-canvas geometry in px, read from its embedded `pixel` map
  # (seeded on add). `Layout.pixel/1` also falls back to legacy flat keys.
  # Values are clamped on READ (not just on the write paths): a tampered/legacy
  # huge stored coord — now that Lattice.to_int also parses numeric strings —
  # must not size a canvas the fit hook can't render (positions cap at
  # @free_max_pos, sizes at @free_max_px).
  defp free_geometry(inst) do
    px = Layout.pixel(inst)
    fx = px["fx"] |> Lattice.to_int(0) |> Lattice.clamp(0, Lattice.free_max_pos())
    fy = px["fy"] |> Lattice.to_int(0) |> Lattice.clamp(0, Lattice.free_max_pos())
    fw = px["fw"] |> Lattice.to_int(@free_min_px) |> Lattice.clamp(@free_min_px, @free_max_px)
    fh = px["fh"] |> Lattice.to_int(@free_min_px) |> Lattice.clamp(@free_min_px, @free_max_px)
    {fx, fy, fw, fh}
  end

  # The logical **content** dimensions (px): grow to contain every widget (+
  # margin). The width floor is deliberately small — DashboardFreeFit widens the
  # canvas to at least the container width, so an empty/narrow layout renders at
  # natural size (the container is its "normal" width) and only a layout wider
  # than the container scales down. The height floor keeps an empty canvas a
  # usable drop area.
  defp free_canvas_dims(layout) do
    Enum.reduce(layout, {320, 480}, fn inst, {mw, mh} ->
      {fx, fy, fw, fh} = free_geometry(inst)
      {max(mw, fx + fw + 80), max(mh, fy + fh + 80)}
    end)
  end

  # Resolve the widget type for an instance and render its LiveComponent. The
  # widget's `size` is the placement for the layout being viewed (so density-aware
  # widgets adapt), falling back to the default layout when none is given (pixel mode).
  # A placed widget is re-gated by the same visibility rule as the catalog
  # (module enabled + scope permission) — so DISABLING a module immediately
  # stops its widgets rendering/querying (a fresh ModuleRegistry lookup). A
  # scope PERMISSION revocation uses the mount-time scope, so it takes effect
  # on the next remount, not mid-session. The card chrome stays, so the
  # instance can still be removed or moved while unavailable.
  attr(:inst, :map, required: true)
  attr(:scope, :any, required: true)
  attr(:placement, :map, default: nil)
  attr(:context, :map, default: %{})

  def widget_body(assigns) do
    # PIXEL mode has no grid placement — derive cells from the real px box so
    # size-aware widgets (the note's content-aware type) see their true box.
    placement = assigns.placement || pixel_cells(assigns.inst)
    widget = Registry.get(assigns.inst["widget_key"])

    # Resolve binds HERE, in the host, so the widget receives the ordinary
    # settings shape it has always received and needs no change to become
    # context-aware. `unresolved` drives the placeholder below.
    {settings, unresolved} = Binds.resolve(assigns.inst, assigns.context, assigns.scope)

    assigns =
      assigns
      |> assign(:widget, widget)
      |> assign(:placement, placement)
      |> assign(:resolved_settings, settings)
      |> assign(:unresolved, unresolved)
      |> assign(:available, widget && Registry.visible_for_scope?(widget, assigns.scope))

    ~H"""
    <div :if={is_nil(@widget)} class="card bg-base-100 h-full">
      <div class="card-body p-4 text-sm text-base-content/50">
        {gettext("Unknown widget")}: {@inst["widget_key"]}
      </div>
    </div>
    <div :if={@widget && !@available} class="card bg-base-100 h-full">
      <div class="card-body p-4 items-center justify-center text-center text-sm text-base-content/50">
        <.icon name="hero-lock-closed" class="w-5 h-5" />
        <span>
          {@widget.name} — {gettext("unavailable (module disabled or access restricted)."
          )}
        </span>
      </div>
    </div>
    <%!-- A widget bound to something this page cannot supply gets an explicit
          card, never a hidden one: hiding it reads as "my widget was deleted"
          and leaves an unexplained hole in the grid. Falling back to some
          arbitrary first record would be worse — that is how one project's
          numbers end up on another project's screen. --%>
    <div
      :if={@widget && @available && @unresolved != []}
      class="card bg-base-100 h-full border border-dashed border-base-300"
    >
      <div class="card-body p-4 items-center justify-center text-center text-sm text-base-content/50 gap-1">
        <.icon name="hero-link-slash" class="w-5 h-5" />
        <span class="font-medium">{@widget.name}</span>
        <span>{missing_context_hint(@widget, @unresolved)}</span>
      </div>
    </div>
    <.live_component
      :if={@widget && @available && @unresolved == []}
      module={@widget.component}
      id={@inst["id"]}
      settings={@resolved_settings}
      view={(@placement || %{})["view"] || @inst["view"]}
      size={%{w: @placement["w"], h: @placement["h"]}}
      scope={@scope}
      context={@context}
    />
    """
  end

  # Names the missing subject in the viewer's language. The widget's own
  # settings-field LABEL is already translated catalog data supplied by the
  # provider ("Project" -> "Projekt"), so it is the one translated noun
  # available here — far better than the context key's last segment, which
  # would drop a raw English word into an otherwise translated sentence.
  defp missing_context_hint(widget, kinds) do
    case subject_labels(widget, kinds) do
      "" ->
        gettext("Shown when this dashboard is on a page that provides what it needs.")

      subject ->
        gettext("Shown when this dashboard is on a page with a %{subject}.", subject: subject)
    end
  end

  defp subject_labels(%Widget{settings_schema: schema}, kinds) when is_list(schema) do
    kinds
    |> Enum.map(fn kind ->
      case Enum.find(schema, &(&1[:context] == kind)) do
        %{label: label} when is_binary(label) -> translate_catalog(label)
        _ -> nil
      end
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.map_join(", ", &String.downcase/1)
  end

  defp subject_labels(_widget, _kinds), do: ""

  attr(:kinds, :list, required: true)
  attr(:context, :map, required: true)

  @doc """
  The **preview-as** bar: pick a stand-in subject while designing.

  Only rendered when something on the canvas is actually bound to "the one this
  page is about". Without it, every such widget shows its "needs a project"
  placeholder for the whole time you are designing, which teaches the wrong
  lesson — it looks like the widget is broken rather than waiting for a page.

  The options come from the provider itself: whichever catalog widget declares
  a settings field for this context kind already ships the picker list, so this
  bar needs no knowledge of what a project is.
  """
  def preview_bar(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-2 border-b border-base-300 bg-base-200/60 px-4 py-1.5">
      <span class="text-xs font-medium opacity-70">{gettext("Preview as")}</span>
      <form :for={kind <- @kinds} phx-change="preview_as" class="flex items-center gap-1">
        <input type="hidden" name="kind" value={kind} />
        <select name="value" class="select select-xs select-bordered">
          <option value="">{subject_placeholder(kind)}</option>
          <option
            :for={{label, value} <- context_options(kind)}
            value={value}
            selected={@context[kind] == value}
          >
            {label}
          </option>
        </select>
      </form>
      <span class="text-xs opacity-50">
        {gettext("Only changes what you see here.")}
      </span>
    </div>
    """
  end

  # Reuse the provider's own option list for this context kind — the same list
  # its "a specific one" picker offers. Tuples are {label, value}; a plain
  # string list is both.
  defp context_options(kind) do
    Enum.find_value(Registry.list(), [], fn widget ->
      case Enum.find(widget.settings_schema, &(&1[:context] == kind)) do
        %{options: options} when options != [] -> Enum.map(options, &normalize_option/1)
        _ -> nil
      end
    end)
  end

  defp normalize_option({label, value}), do: {label, value}
  defp normalize_option(value), do: {value, value}

  defp subject_placeholder(kind) do
    gettext("Pick a %{subject}", subject: kind |> String.split(".") |> List.last())
  end

  attr(:catalog, :list, required: true)

  # A slide-over panel floating above the grid (never squeezing it), closed by
  # default — the "Widgets" button or the in-panel X toggles it. Entries are
  # grouped by the module that PROVIDES the widget (Built-in first). They CLICK
  # to add at the first free spot, or DRAG OUT onto the grid/canvas to place
  # directly (DashboardCatalogDrag — a drag starts after a small movement
  # threshold, so plain clicks keep working).
  def catalog_drawer(assigns) do
    assigns = assign(assigns, :sections, catalog_sections(assigns.catalog))

    ~H"""
    <%!-- Always rendered, hidden by default: JS.toggle flips display client-side
    (LiveView keeps JS-toggled visibility across patches), so opening is
    instant. No entrance animation: sliding in from translateX(100%)
    momentarily overflows the container's right edge and flashes a page
    scrollbar. --%>
    <div
      id="dashboard-catalog"
      phx-hook="DashboardCatalogDrag"
      style="display: none"
      class="absolute bottom-0 right-0 top-0 z-20 w-72 overflow-auto border-l border-base-300 bg-base-100 shadow-xl"
    >
      <div class="flex items-center justify-between border-b border-base-300 p-3">
        <span class="text-sm font-semibold">
          {gettext("Widget catalog")}
        </span>
        <button
          type="button"
          phx-click={JS.hide(to: "#dashboard-catalog")}
          class="btn btn-ghost btn-xs btn-square"
          title={gettext("Close")}
        >
          <.icon name="hero-x-mark" class="w-4 h-4" />
        </button>
      </div>
      <div :for={{label, widgets} <- @sections} class="p-2">
        <div class="px-2 pb-1 pt-1 text-xs font-medium uppercase tracking-wide text-base-content/40">
          {label}
        </div>
        <div class="flex flex-col gap-2">
          <button
            :for={widget <- widgets}
            type="button"
            phx-click="add_widget"
            phx-value-key={widget.key}
            data-widget-key={widget.key}
            data-w={widget.default_size.w}
            data-h={widget.default_size.h}
            title={gettext("Click to add, or drag onto the dashboard")}
            class="text-left p-2 rounded hover:bg-base-200 flex gap-2 items-start cursor-grab"
          >
            <.icon name={widget.icon} class="w-5 h-5 mt-0.5 text-base-content/60" />
            <span>
              <span class="block text-sm font-medium">{translate_catalog(widget.name)}</span>
              <span class="block text-xs text-base-content/50">
                {translate_catalog(widget.description)}
              </span>
            </span>
          </button>
        </div>
      </div>
    </div>
    """
  end

  # Catalog entries grouped by providing module, Built-in (this module's own
  # widgets) first, other providers alphabetically. Entries keep their registry
  # order within a section.
  defp catalog_sections(catalog) do
    catalog
    |> Enum.group_by(&provider_label/1)
    |> Enum.sort_by(fn {label, _widgets} -> {label != builtin_label(), label} end)
  end

  defp provider_label(%Widget{source: PhoenixKitDashboards}), do: builtin_label()

  defp provider_label(%Widget{source: source}) when is_atom(source) and not is_nil(source) do
    # Providers implement PhoenixKit.Module, whose module_name/0 is the
    # human-readable name ("Projects"); fall back to the module's last segment.
    if function_exported?(source, :module_name, 0) do
      source.module_name()
    else
      source |> Module.split() |> List.last()
    end
  end

  defp provider_label(_widget), do: builtin_label()

  defp builtin_label, do: gettext("Built-in")

  # Settings form generated from the widget type's settings_schema.
  attr(:instance, :map, required: true)
  attr(:mode, :string, required: true)
  attr(:active_layout, :string, required: true)
  attr(:grid_placement, :map, default: nil)
  attr(:cols, :integer, required: true)
  attr(:max_rows, :integer, required: true)
  attr(:bind_sources, :map, default: %{})
  attr(:view, :string, default: nil, doc: "the view chosen in the form, while it is open")

  def settings_modal(assigns) do
    widget = Registry.get(assigns.instance["widget_key"])
    {fx, fy, fw, fh} = free_geometry(assigns.instance)

    # Show the RESOLVED size for the layout being edited (matches what's on screen, incl.
    # derived layouts) so saving doesn't overwrite a derived size with the default.
    grid = assigns.grid_placement || Layout.placement(assigns.instance, assigns.active_layout)

    assigns =
      assign(assigns,
        widget: widget,
        limits: size_limits(assigns.instance, assigns.active_layout, assigns.cols),
        free?: assigns.mode == "free",
        free_min_px: @free_min_px,
        free_max_px: @free_max_px,
        fw: fw,
        fh: fh,
        fx: fx,
        fy: fy,
        grid_w: grid["w"],
        grid_h: grid["h"],
        # 1-based for the form; the placement stores 0-based cells.
        grid_x: (grid["x"] || 0) + 1,
        grid_y: (grid["y"] || 0) + 1,
        # The view the form shows fields for: the one just picked in it, else
        # the saved one — a field for another view hides as soon as you switch.
        form_view: assigns.view || grid["view"] || assigns.instance["view"]
      )

    ~H"""
    <.modal show={true} on_close="close_settings" id="widget-settings-modal">
      <:title>
        {gettext("Widget settings")}
        <span :if={@widget} class="text-base-content/50 text-sm">
          — {translate_catalog(@widget.name)}
        </span>
      </:title>

      <%!-- phx-change reports the bind-source picker: its "which one" field
      and hint depend on the chosen source, and without a change event they
      would only update after saving and reopening — which reads as a dead
      dropdown. --%>
      <form
        id="widget-settings-form"
        phx-submit="save_settings"
        phx-change="settings_changed"
        class="flex flex-col gap-3"
      >
          <.select
            :if={@widget && @widget.views != []}
            name="view"
            label={gettext("View")}
            value={(@grid_placement || %{})["view"] || @instance["view"]}
            options={Enum.map(@widget.views, fn v -> {translate_catalog(v.name), v.key} end)}
          />
          <div :if={@widget}>
            <span class="fieldset-legend text-sm">
              {if @free?,
                do: gettext("Size & position (px)"),
                else: gettext("Size")}
            </span>
            <div :if={@free?} class="grid grid-cols-4 items-end gap-2">
              <.input
                type="number"
                name="fw"
                value={@fw}
                min={@free_min_px}
                max={@free_max_px}
                label={gettext("Width")}
              />
              <.input
                type="number"
                name="fh"
                value={@fh}
                min={@free_min_px}
                max={@free_max_px}
                label={gettext("Height")}
              />
              <.input
                type="number"
                name="fx"
                value={@fx}
                min="0"
                label={gettext("X")}
              />
              <.input
                type="number"
                name="fy"
                value={@fy}
                min="0"
                label={gettext("Y")}
              />
            </div>
            <div :if={!@free?} class="grid grid-cols-4 items-end gap-2">
              <%!-- min is HTML-permissive (1): the real floor is server-clamped,
              and the "Allow smaller" checkbox in this same submit may drop it —
              a strict min attr would block that save via native validation. --%>
              <.input
                type="number"
                name="w"
                value={@grid_w}
                min="1"
                max={@limits.max_w}
                label={gettext("Width")}
              />
              <.input
                type="number"
                name="h"
                value={@grid_h}
                min="1"
                max={@limits.max_h}
                label={gettext("Height")}
              />
              <%!-- Column/Row maxima are HTML-permissive too: a tight max is
              computed from the CURRENT width, so "shrink + move right" in one
              save would trip native validation. The server clamps exactly. --%>
              <.input
                type="number"
                name="x"
                value={@grid_x}
                min="1"
                max={@cols}
                label={gettext("Column")}
              />
              <.input
                type="number"
                name="y"
                value={@grid_y}
                min="1"
                max={@max_rows}
                label={gettext("Row")}
              />
            </div>
            <div :if={!@free?} class="mt-2">
              <.checkbox
                name="min_override"
                label={gettext("Allow smaller than recommended")}
                checked={@instance["min_override"] == true}
              />
              <p class="mt-0.5 text-xs text-base-content/50">
                {gettext("Drops this widget's minimum size to 1×1 — it may render cramped below the recommended size."
                )}
              </p>
            </div>
            <p class="mt-1 text-xs text-base-content/50">
              {if @free?,
                do: gettext("Tip: drag the bottom-right corner to resize."),
                else:
                  gettext("Tip: drag the widget by its grip to any cell; drag the bottom-right corner to resize."
                  )}
            </p>
          </div>
          <.settings_field
            :for={field <- (@widget && @widget.settings_schema) || []}
            :if={field_for_view?(field, @form_view)}
            field={field}
            value={Map.get(@instance["settings"] || %{}, field.key)}
            bind={field[:context] && Binds.binds(@instance)[field[:context]]}
            source={field[:context] && @bind_sources[field[:context]]}
          />
          <.kept_settings
            :if={@widget}
            schema={@widget.settings_schema}
            settings={@instance["settings"] || %{}}
            view={@form_view}
          />
      </form>

      <%!-- Buttons live in the :actions slot — OUTSIDE the modal's scrollable
      content area (in-form buttons flush at its bottom edge made daisyUI's
      .btn:active press-nudge overflow the container and flash its scrollbar).
      The submit stays associated with the form via the form= attribute. --%>
      <:actions>
        <button type="button" phx-click="close_settings" class="btn btn-ghost btn-sm">
          {gettext("Cancel")}
        </button>
        <button
          type="submit"
          form="widget-settings-form"
          phx-disable-with={gettext("Saving…")}
          class="btn btn-primary btn-sm"
        >
          {gettext("Save")}
        </button>
      </:actions>
    </.modal>
    """
  end

  # A field for other views is not shown but still posted, so saving in
  # another view keeps it (the dial's numbers survive a switch to digital).
  defp field_for_view?(%{views: views}, view) when is_list(views),
    do: is_nil(view) or view in views

  defp field_for_view?(_field, _view), do: true

  attr(:schema, :list, required: true)
  attr(:settings, :map, required: true)
  attr(:view, :string, default: nil)

  def kept_settings(assigns) do
    ~H"""
    <input
      :for={field <- @schema}
      :if={not field_for_view?(field, @view)}
      type="hidden"
      name={"settings[#{field.key}]"}
      value={kept_value(Map.get(@settings, field.key, field.default))}
    />
    """
  end

  defp kept_value(v) when v in [true, "true"], do: "true"
  defp kept_value(v) when v in [false, "false", nil], do: "false"
  defp kept_value(v), do: to_string(v)

  # Generated from the widget type's settings_schema. Dynamic field names
  # (`settings[<key>]`) bind via raw name=/value= — core form components accept
  # that (no %FormField{}) and give us the daisyUI 5 wrapper + label wiring.
  attr(:field, :map, required: true)
  attr(:value, :any, required: true)
  attr(:bind, :any, default: nil)
  attr(:source, :any, default: nil)

  # Long-form text gets the kit's own rich editor rather than a bare textarea —
  # it is what every other content surface here uses, and its mode (hybrid /
  # visual / markdown / html) follows the site-wide Settings → Content Editor
  # choice instead of being decided per widget.
  #
  # Leaf reports content to the HOST process (`{:leaf_changed, …}`), never to a
  # LiveComponent, so `BuilderLive` collects it and merges it on save — see
  # `settings_leaf_id/1` for the id contract that ties the two together.
  def settings_field(%{field: %{type: :text}} = assigns) do
    ~H"""
    <div class="flex flex-col gap-1">
      <span class="text-sm font-medium">{translate_catalog(@field[:label]) || @field.key}</span>
      <%!-- Both nonces on every Leaf render: see `PhoenixKitDashboards.Web.CSP`. --%>
      <.live_component
        module={Leaf}
        id={settings_leaf_id(@field.key)}
        content={@value || ""}
        mode={editor_mode()}
        height="240px"
        debounce={400}
        script_nonce={PhoenixKitDashboards.Web.CSP.nonce(:script) || ""}
        style_nonce={PhoenixKitDashboards.Web.CSP.nonce(:style)}
      />
    </div>
    """
  end

  def settings_field(%{field: %{type: :boolean}} = assigns) do
    ~H"""
    <.checkbox
      name={"settings[#{@field.key}]"}
      label={translate_catalog(@field[:label]) || @field.key}
      checked={@value in [true, "true"]}
    />
    """
  end

  # A field the provider marked with a context kind is not just a pick — it can
  # FOLLOW the page it is shown on, or the person looking at it. The three
  # sources are one dropdown in plain words; the fixed list stays underneath and
  # only when "a specific one" is chosen, so the common case is one choice, not
  # two. See `PhoenixKitDashboards.Binds` for why the choice is stored beside
  # `settings` rather than inside it.
  def settings_field(%{field: %{context: kind}} = assigns) when is_binary(kind) do
    assigns = assign(assigns, :source, assigns.source || bind_source(assigns.bind))

    ~H"""
    <div class="flex flex-col gap-1">
      <.select
        name={"binds[#{@field[:context]}]"}
        label={translate_catalog(@field[:label]) || @field.key}
        value={@source}
        options={[
          {gettext("The one this page is about"), "slot"},
          {gettext("Mine"), "viewer"},
          {gettext("A specific one"), "pin"}
        ]}
      />
      <.select
        :if={@source == "pin"}
        name={"settings[#{@field.key}]"}
        label={gettext("Which one")}
        value={@value}
        options={@field[:options] || []}
      />
      <p :if={@source == "slot"} class="text-xs text-base-content/50">
        {gettext("Follows whichever page this dashboard is shown on.")}
      </p>
      <p :if={@source == "viewer"} class="text-xs text-base-content/50">
        {gettext("Each person sees their own.")}
      </p>
    </div>
    """
  end

  def settings_field(%{field: %{type: :select}} = assigns) do
    options = translate_options(assigns.field[:options] || [])
    assigns = assign(assigns, :options, keep_stored(options, assigns.value))

    ~H"""
    <.select
      name={"settings[#{@field.key}]"}
      label={translate_catalog(@field[:label]) || @field.key}
      value={@value}
      options={@options}
    />
    """
  end

  def settings_field(%{field: %{type: :datetime}, value: value} = assigns)
      when is_binary(value) and byte_size(value) > 16 do
    # A datetime-local input steps in minutes: a stored value with seconds
    # would fail its validation and block the whole settings form.
    settings_field(%{assigns | value: binary_part(value, 0, 16)})
  end

  def settings_field(assigns) do
    ~H"""
    <.input
      type={
        case @field.type do
          :number -> "number"
          :datetime -> "datetime-local"
          _ -> "text"
        end
      }
      name={"settings[#{@field.key}]"}
      label={translate_catalog(@field[:label]) || @field.key}
      value={@value}
    />
    """
  end

  # Option labels are catalog data like the field's label: translated at
  # render (the catalog is built once, in no one's language). `{group,
  # [options]}` is an option group (Phoenix's options_for_select), its name
  # translated too; a plain string is both label and value, left as it is.
  # A stored value the list no longer offers (a clock's "UTC+5:30", a zone
  # outside the city list) is offered as itself, first. A <select> always
  # submits, so without it the browser shows and saves the first option and
  # one unrelated edit silently rewrites the stored value.
  defp keep_stored(options, value) when is_binary(value) and value != "" do
    if value in option_values(options), do: options, else: [{value, value} | options]
  end

  defp keep_stored(options, _value), do: options

  defp option_values(options) do
    Enum.flat_map(options, fn
      {_group, list} when is_list(list) -> option_values(list)
      {_label, value} -> [to_string(value)]
      value -> [to_string(value)]
    end)
  end

  defp translate_options(options) do
    Enum.map(options, fn
      {group, list} when is_list(list) -> {translate_catalog(group), translate_options(list)}
      {label, value} -> {translate_catalog(label), value}
      value -> value
    end)
  end

  # An instance placed before context existed has no bind at all, and its
  # stored uuid is a deliberate historical choice — it resolves as a PIN, never
  # silently reinterpreted as "this page's". Reinterpreting saved data is how
  # someone's board quietly starts showing a different project.
  @doc """
  The DOM/editor id for a rich settings field.

  Leaf's `{:leaf_changed, %{editor_id: …}}` is how the host learns what was
  typed, so the id has to be reversible back to the settings key. The modal
  edits one widget at a time, so the field key alone is unambiguous.
  """
  @spec settings_leaf_id(String.t()) :: String.t()
  def settings_leaf_id(field_key), do: "pk-dash-set-" <> field_key

  @doc "The settings key behind a `settings_leaf_id/1`, or `nil`."
  @spec settings_leaf_key(String.t()) :: String.t() | nil
  def settings_leaf_key("pk-dash-set-" <> field_key) when field_key != "", do: field_key
  def settings_leaf_key(_other), do: nil

  # Site-wide editor mode. Leaf's mode clauses have no catch-all, so anything
  # unrecognised must be normalised here rather than blowing up inside Leaf.
  defp editor_mode do
    normalize_mode(PhoenixKit.Settings.get_editor_mode())
  rescue
    _ -> :hybrid
  end

  defp normalize_mode(mode) when mode in [:visual, :hybrid, :markdown, :html], do: mode
  defp normalize_mode(_mode), do: :hybrid

  defp bind_source(nil), do: "pin"
  defp bind_source("slot"), do: "slot"
  defp bind_source("viewer"), do: "viewer"
  defp bind_source(%{"pin" => _}), do: "pin"
  defp bind_source(_other), do: "pin"

  def pixel_cells(inst) do
    px = Layout.pixel(inst)

    %{
      "w" => max(round(Lattice.to_int(px["fw"], 0) / Lattice.cell()), 1),
      "h" => max(round(Lattice.to_int(px["fh"], 0) / Lattice.cell()), 1)
    }
  end

  def settings_instance_data(dashboard, instance_id) do
    Enum.find(dashboard.layout, &(&1["id"] == instance_id))
  end
end
