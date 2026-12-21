defmodule PhoenixKitDashboards.Web.SlotComponents do
  @moduledoc """
  The chrome around a dashboard rendered **in a slot** — the header, the
  several-dashboards switcher, the empty state and the board frame.

  Shared by `Web.SlotLive` (a module's dashboard tab) and the admin home, so
  the two surfaces cannot drift apart in how they name things or where the
  edit affordance sits.

  ## One horizontal tab strip, ever

  A dashboard already draws a tab strip for its own named layouts ("Layout 1",
  "Wall TV"). Putting a second strip above it — one meaning "which dashboard",
  one meaning "which layout of this dashboard" — is a collision every panel
  seat independently flagged, and people would click the wrong row for a year.
  So when a slot holds several dashboards they render as the strip, and the
  layout picker degrades to a compact `Layout: …` select inside the board.
  """

  use PhoenixKitWeb, :html
  use Gettext, backend: PhoenixKitDashboards.Gettext

  import PhoenixKitDashboards.Web.BuilderComponents, only: [grid_mode: 1, free_mode: 1]

  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKitDashboards.Layouts
  alias PhoenixKitDashboards.Paths
  alias PhoenixKitDashboards.Schemas.Dashboard
  alias PhoenixKitDashboards.Slot
  alias PhoenixKitDashboards.Web.Helpers

  attr(:slot, :any, required: true)
  attr(:dashboards, :list, required: true)
  attr(:active_index, :integer, required: true)
  attr(:tier, :atom, required: true)
  attr(:active, :map, required: true)
  attr(:scope, :any, default: nil)
  attr(:can_fork?, :boolean, default: false)
  attr(:mine?, :boolean, default: false)
  attr(:id_prefix, :string, default: "")
  attr(:active_layout, :any, default: nil)

  def slot_header(assigns) do
    assigns =
      assigns
      |> assign(:layouts, Layouts.layouts(assigns.active))
      |> assign(:mode, Dashboard.layout_mode(assigns.active))
      |> assign(:can_edit?, Helpers.manageable_by?(assigns.active, assigns.scope))
      |> assign(:can_place?, Helpers.can_manage_places?(assigns.scope))
      |> assign(:can_library?, library_access?(assigns.scope))

    assigns =
      assign(
        assigns,
        :menu?,
        assigns.can_edit? or assigns.can_place? or assigns.can_fork? or assigns.mine? or
          assigns.can_library?
      )

    ~H"""
    <div class="flex flex-wrap items-center gap-1.5">
      <%!-- Several dashboards in one slot: THIS is the page's only tab strip. --%>
      <div
        :if={length(@dashboards) > 1}
        role="tablist"
        aria-label={gettext("Dashboards")}
        class="flex min-w-0 flex-nowrap items-center gap-1 overflow-x-auto overflow-y-hidden"
      >
        <.button
          :for={{dashboard, index} <- Enum.with_index(@dashboards)}
          variant={if index == @active_index, do: "primary", else: "ghost"}
          size="sm"
          role="tab"
          aria-selected={to_string(index == @active_index)}
          phx-click="select_dashboard"
          phx-value-index={index}
          class="max-w-48 shrink-0"
        >
          <span class="truncate">{dashboard.title}</span>
        </.button>
      </div>

      <.link
        :if={length(@dashboards) <= 1}
        navigate={Paths.builder(@active.uuid)}
        class="min-w-0 grow truncate text-sm font-semibold hover:text-primary"
      >
        {@active.title}
      </.link>
      <div :if={length(@dashboards) > 1} class="grow"></div>

      <%!-- Which rule won. Only shown when it is not the plain company-wide
      answer, because "Everyone" on every page is noise; "Yours" and the role
      name are the ones that explain why your page differs from a colleague's. --%>
      <span :if={tier_label(@tier)} class="badge badge-ghost badge-sm shrink-0">
        {tier_label(@tier)}
      </span>

      <%!-- A named layout is chosen with a compact select, never a second tab
      strip: the strip above already means "which dashboard", and two rows of
      tabs meaning different things is the collision this design exists to
      avoid. Hidden entirely when there is only one layout. --%>
      <form
        :if={@mode == "grid" and length(@layouts) > 1}
        id={"#{@id_prefix}layout-form"}
        phx-change="select_layout"
        class="shrink-0"
      >
        <select name="layout" class="select select-xs select-bordered" aria-label={gettext("Layout")}>
          <option value="auto" selected={@active_layout == "auto"}>
            {gettext("Fits the screen")}
          </option>
          <option :for={entry <- @layouts} value={entry["id"]} selected={entry["id"] == @active_layout}>
            {PhoenixKitDashboards.Web.BuilderComponents.layout_label(entry)}
          </option>
        </select>
      </form>

      <%!-- A placed board is the one most likely to be put on a wall, so it
      needs fullscreen at least as much as the builder does. Targets THIS
      surface's fit container — the ids are prefixed per surface. --%>
      <button
        id={"#{@id_prefix}fullscreen-btn"}
        phx-hook="DashboardFullscreen"
        data-target={"#{@id_prefix}dashboard-#{if @mode == "free", do: "free", else: "grid"}-fit"}
        type="button"
        class="btn btn-ghost btn-xs btn-square shrink-0"
        title={gettext("Full screen")}
      >
        <.icon name="hero-arrows-pointing-out" class="h-4 w-4" />
      </button>

      <%!-- Everything else is in one ⋮ menu (the boss's pattern, core's
      `table_row_menu`): the header keeps what a viewer uses — the title, the
      size and fullscreen — and the rest no longer crowds it or wraps onto a
      second line on a phone (Max, 2026-12-21). Two different jobs stay two
      entries: "Edit layout" changes what is ON this dashboard, "Change
      dashboard" changes WHICH dashboard is shown here. Copying leaves the
      shared board untouched; going back UNPLACES the copy rather than
      deleting it, so an afternoon of arranging widgets survives the click. --%>
      <.table_row_menu
        :if={@menu?}
        id={"#{@id_prefix}board-menu"}
        label={gettext("Dashboard actions")}
        trigger_size="sm"
        class="-mr-2 shrink-0"
      >
        <.table_row_menu_link
          :if={@can_edit?}
          navigate={Paths.builder(@active.uuid)}
          icon="hero-pencil-square"
          label={gettext("Edit layout")}
        />
        <.table_row_menu_link
          :if={@can_place?}
          navigate={Paths.places()}
          icon="hero-arrows-right-left"
          label={gettext("Change dashboard")}
        />
        <.table_row_menu_divider :if={(@can_edit? or @can_place?) and (@can_fork? or @mine?)} />
        <.table_row_menu_button
          :if={@can_fork?}
          phx-click="fork_personal"
          icon="hero-user"
          label={gettext("Make it mine")}
        />
        <.table_row_menu_button
          :if={@mine?}
          phx-click="reset_personal"
          icon="hero-arrow-uturn-left"
          label={gettext("Use the shared one")}
        />
        <.table_row_menu_divider :if={
          @can_library? and (@can_edit? or @can_place? or @can_fork? or @mine?)
        } />
        <.table_row_menu_link
          :if={@can_library?}
          navigate={Paths.index()}
          icon="hero-squares-2x2"
          label={gettext("All dashboards")}
        />
      </.table_row_menu>
    </div>
    """
  end

  # The library is the module's own page: only someone holding the module's
  # permission can open it, so only they get the link.
  defp library_access?(%Scope{} = scope), do: Scope.has_module_access?(scope, "dashboards")

  defp library_access?(_scope), do: false

  attr(:slot, :any, default: nil)
  attr(:scope, :any, default: nil)
  attr(:any_dashboards?, :boolean, default: true)

  def slot_empty(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-xl border-2 border-dashed border-base-300">
      <div class="card-body items-center gap-2 py-10 text-center">
        <.icon name="hero-squares-2x2" class="h-8 w-8 opacity-40" />
        <p class="text-sm opacity-70">
          {gettext("No dashboard is shown here yet.")}
        </p>
        <%!-- Sending someone to the picker when nothing exists to pick is the
        same dead end the Places page had: point at the work instead. --%>
        <p :if={@slot && not @any_dashboards?} class="max-w-md text-sm opacity-60">
          {gettext("Build one first — then come back here and choose where it appears.")}
        </p>
        <.button :if={@slot && not @any_dashboards?} size="sm" navigate={Paths.new()}>
          <.icon name="hero-plus" class="h-4 w-4" />
          {gettext("Create a dashboard")}
        </.button>
        <.button :if={@slot && @any_dashboards?} size="sm" navigate={Paths.places()}>
          {gettext("Choose a dashboard")}
        </.button>
      </div>
    </div>
    """
  end

  attr(:active, :map, required: true)
  attr(:mode, :string, required: true)
  attr(:active_layout, :any, required: true)
  attr(:design_h, :integer, required: true)
  attr(:context, :map, default: %{})
  attr(:id_prefix, :string, default: "")
  attr(:scope, :any, default: nil)

  def slot_board(assigns) do
    ~H"""
    <%!-- The board grows with its widgets and the page scrolls: no fixed
    height, no inner scroll (a fixed-height box shrank the board and cut its
    lists mid-row). --%>
    <div :if={@mode == "grid"} class="flex flex-col">
      <.grid_mode
        dashboard={@active}
        scope={@scope}
        active_layout={@active_layout}
        show_grid_lines={false}
        empty={@active.layout == []}
        readonly
        id_prefix={@id_prefix}
        context={@context}
      />
    </div>
    <div
      :if={@mode == "free"}
      class="flex flex-col overflow-hidden rounded-lg border border-base-200"
      style="height: 75vh;"
    >
      <.free_mode
        dashboard={@active}
        scope={@scope}
        readonly
        id_prefix={@id_prefix}
        context={@context}
      />
    </div>
    """
  end

  @doc """
  Human name for the audience rule that won, or `nil` for the company-wide
  default (which needs no label).
  """
  @spec tier_label(atom()) :: String.t() | nil
  def tier_label(:personal), do: gettext("Yours")
  def tier_label(:role), do: gettext("For your role")
  def tier_label(_tier), do: nil

  @doc "Whether a slot may hold more than one dashboard (drives the strip)."
  @spec many?(Slot.t() | nil) :: boolean()
  def many?(%Slot{} = slot), do: Slot.many?(slot)
  def many?(_slot), do: false
end
