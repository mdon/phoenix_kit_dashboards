defmodule PhoenixKitDashboards do
  @moduledoc """
  Customizable dashboards for PhoenixKit.

  Lets users compose dashboard pages from **widgets** contributed by any
  PhoenixKit module. A widget is a self-contained `Phoenix.LiveComponent`; a
  dashboard is a free-form 2D grid of placed widget instances, each with its own
  size, position, and settings. Layouts are persisted per user (personal
  dashboards) and per system/role (shared dashboards).

  ## Architecture

  - `PhoenixKitDashboards.Widget` — the widget **type** struct + the plain-map
    provider contract (`phoenix_kit_widgets/0`).
  - `PhoenixKitDashboards.Registry` — runtime discovery + cached catalog (the union
    of every module's `phoenix_kit_widgets/0`, including this one's), filtered by
    module enablement and permissions.
  - `PhoenixKitDashboards.Widgets.*` — this module's built-in widgets (note, clock,
    module-stats), exposed via `phoenix_kit_widgets/0` like any other provider.
  - `PhoenixKitDashboards.Schemas.Dashboard` + `PhoenixKitDashboards.Dashboards` —
    the dashboard schema (JSONB `layout`) and its context. The backing table
    (`phoenix_kit_dashboards`) was originally created by core's versioned
    migrations `V133`/`V139`; its future shape is now owned by this module's
    own migration chain (`PhoenixKitDashboards.Migrations`, marker
    `pkd_schema:<N>`) — see `migration_module/0`.
  - `PhoenixKitDashboards.Web.*` — the manage + builder LiveViews.

  ## Exposing widgets from another module

  Any module can contribute widgets by defining a zero-arity
  `phoenix_kit_widgets/0` returning plain maps — no dependency on this package:

      def phoenix_kit_widgets do
        [%{key: "emails.deliverability", name: "Deliverability",
           module_key: "emails", component: PhoenixKitEmails.Widgets.DeliverabilityLive,
           default_size: %{w: 6, h: 2}}]
      end

  See `PhoenixKitDashboards.Widget` for the full contract.
  """

  use PhoenixKit.Module
  use Gettext, backend: PhoenixKitDashboards.Gettext

  require Logger

  alias PhoenixKit.Dashboard.Tab
  alias PhoenixKit.Settings
  alias PhoenixKit.Users.Permissions

  @module_key "dashboards"

  # version/0 can't drift from mix.exs on a release (baked in at compile time —
  # no Mix at runtime). Same pattern as phoenix_kit_projects.
  @version Mix.Project.config()[:version]

  # ── Required callbacks ─────────────────────────────────────────────

  @impl PhoenixKit.Module
  def module_key, do: @module_key

  @impl PhoenixKit.Module
  def module_name, do: "Dashboards"

  @impl PhoenixKit.Module
  def enabled? do
    Settings.get_boolean_setting("dashboards_enabled", false)
  rescue
    _ -> false
  catch
    :exit, _ -> false
  end

  @impl PhoenixKit.Module
  def enable_system do
    result = Settings.update_boolean_setting_with_module("dashboards_enabled", true, @module_key)
    # Rebuild the widget catalog so a provider installed/enabled alongside this
    # module is picked up without a BEAM restart (core has no module-toggle
    # event to hook, so this refreshes on our own toggle at least).
    PhoenixKitDashboards.Registry.refresh()
    # Slots come and go with their modules exactly like widgets do, so the two
    # catalogs must be rebuilt together — a provider enabled alongside this
    # module would otherwise contribute widgets but no places to put them.
    PhoenixKitDashboards.Slots.refresh()
    result
  end

  @impl PhoenixKit.Module
  def disable_system do
    Settings.update_boolean_setting_with_module("dashboards_enabled", false, @module_key)
  end

  # ── Optional callbacks ─────────────────────────────────────────────

  @impl PhoenixKit.Module
  def version, do: @version

  # phoenix_kit_dashboards' future shape now belongs to this chain — see
  # PhoenixKitDashboards.Migrations. Core's V133/V139 still create the
  # V1-adopted shape on every install; nothing else changes.
  @impl PhoenixKit.Module
  def migration_module, do: PhoenixKitDashboards.Migrations

  @doc """
  The manifest of this module's tables, for `mix phoenix_kit.repair` and
  `mix phoenix_kit.doctor`, generated from `PhoenixKitDashboards.Migrations`.
  """
  @impl PhoenixKit.Module
  def expected_schema, do: PhoenixKitDashboards.ExpectedSchema

  @impl PhoenixKit.Module
  def permission_metadata do
    %{
      key: @module_key,
      label: "Dashboards",
      icon: "hero-squares-2x2",
      description: "Build custom dashboard pages from widgets exposed by any module",
      # The base key builds and keeps one's own private dashboards and opens
      # the shared ones. `dashboards.manage` changes what everyone sees:
      # creating, editing and deleting shared (and role) dashboards, and
      # choosing what each place shows. `migrate_legacy/0` grants it once to
      # every role that held `dashboards` before the split.
      sub_permissions: [
        %{
          key: "manage",
          label: "Manage shared dashboards and places",
          description:
            "Create, edit and delete dashboards everyone sees, and choose which dashboard each place shows"
        }
      ],
      # Renders the label translated in the admin permissions matrix, the same
      # way the sidebar tabs below translate theirs.
      gettext_backend: PhoenixKitDashboards.Gettext,
      gettext_domain: "default"
    }
  end

  @manage_backfill_key "dashboards_manage_backfilled"

  @doc """
  One-time data repairs core calls on every boot; each carries its own
  "already done" flag and runs once.

    * `dashboards.manage` is granted to every role that already holds the
      base `dashboards` key, so nobody loses the right to change shared
      dashboards and places when it moves behind the sub-key. A role granted
      `dashboards` afterwards gets the narrow meaning, and a later revoke
      sticks. The flag is set only once every grant succeeded, so a failed
      pass retries on the next boot.
  """
  @impl PhoenixKit.Module
  def migrate_legacy do
    if Settings.get_setting(@manage_backfill_key) == "true",
      do: :ok,
      else: backfill_manage_permission()
  rescue
    error ->
      Logger.warning("[PhoenixKitDashboards] migrate_legacy failed: #{Exception.message(error)}")
      {:error, Exception.message(error)}
  end

  @doc false
  # `:grant` and `:role_grants` are options only so a test can make a grant
  # or the lookup fail and prove the flag then stays unset; production always
  # uses core's grant and `role_grants/0`.
  def backfill_manage_permission(opts \\ []) do
    grant = Keyword.get(opts, :grant, &Permissions.grant_permission/3)
    role_grants = Keyword.get(opts, :role_grants, &role_grants/0)
    key = "#{@module_key}.manage"

    failures =
      for {role_uuid, granted} <- role_grants.(),
          @module_key in granted,
          key not in granted,
          result = grant.(role_uuid, key, nil),
          not match?({:ok, _}, result) do
        {role_uuid, result}
      end

    with [] <- failures,
         {:ok, _} <-
           Settings.update_setting_with_module(@manage_backfill_key, "true", @module_key) do
      :ok
    else
      failed ->
        Logger.warning(
          "[PhoenixKitDashboards] #{key} backfill incomplete, will retry next boot: " <>
            inspect(failed)
        )

        {:error, {:manage_backfill_incomplete, failed}}
    end
  end

  # Every role's granted keys, read with a query that RAISES on failure (and
  # `migrate_legacy/0` rescues it, leaving the flag unset). Core's
  # `Permissions.get_permissions_for_role/1` rescues a query error to `[]`,
  # which would read as "this role has no `dashboards`" and set the flag for
  # good with the role never granted the sub-key.
  defp role_grants do
    import Ecto.Query, only: [from: 2]

    from(rp in PhoenixKit.Users.RolePermission, select: {rp.role_uuid, rp.module_key})
    |> PhoenixKit.RepoHelper.repo().all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @impl PhoenixKit.Module
  def admin_tabs do
    own_tabs() ++ PhoenixKitDashboards.Slots.module_tabs()
  end

  # This module's OWN pages. The slot-generated tabs are appended separately by
  # `admin_tabs/0` so the two lists stay legible: these are fixed, those are
  # whatever the installed modules currently declare.
  defp own_tabs do
    [
      %Tab{
        id: :admin_dashboards,
        label: "Dashboards",
        gettext_backend: PhoenixKitDashboards.Gettext,
        gettext_domain: "default",
        icon: "hero-squares-2x2",
        path: "dashboards",
        priority: 650,
        level: :admin,
        permission: @module_key,
        # NOT a plain prefix match. A slot's page lives under this module's
        # namespace, so a bare prefix highlighted BOTH this tab and the slot's
        # own tab under its module at the same time — two sidebar entries lit
        # for one page. Everything else under `dashboards/` still belongs to
        # this tab.
        match: slot_aware_match(),
        group: :admin_modules,
        live_view: {PhoenixKitDashboards.Web.DashboardsLive, :index}
      },
      # Hidden tabs. Routes are generated in declaration order, so the static
      # "dashboards/new" MUST come before the dynamic "dashboards/:uuid" or the
      # builder route would swallow it.
      %Tab{
        id: :admin_dashboards_new,
        label: "New Dashboard",
        gettext_backend: PhoenixKitDashboards.Gettext,
        gettext_domain: "default",
        path: "dashboards/new",
        priority: 651,
        level: :admin,
        permission: @module_key,
        parent: :admin_dashboards,
        visible: false,
        live_view: {PhoenixKitDashboards.Web.DashboardFormLive, :new}
      },
      %Tab{
        id: :admin_dashboards_edit,
        label: "Dashboard Settings",
        gettext_backend: PhoenixKitDashboards.Gettext,
        gettext_domain: "default",
        path: "dashboards/:uuid/edit",
        priority: 652,
        level: :admin,
        permission: @module_key,
        parent: :admin_dashboards,
        visible: false,
        live_view: {PhoenixKitDashboards.Web.DashboardFormLive, :edit}
      },
      # Static, so it MUST precede the dynamic "dashboards/:uuid" below or the
      # builder route swallows it (same landmine as "dashboards/new").
      %Tab{
        id: :admin_dashboards_places,
        label: "Places",
        gettext_backend: PhoenixKitDashboards.Gettext,
        gettext_domain: "default",
        icon: "hero-rectangle-group",
        path: "dashboards/places",
        priority: 652,
        level: :admin,
        # What a place shows is site-wide (the admin home for everyone).
        permission: "dashboards.manage",
        parent: :admin_dashboards,
        match: :exact,
        # VISIBLE, unlike this module's other hidden pages: it is a place an
        # administrator navigates to, not a step inside another flow, and the
        # Dashboards section otherwise offered no subtabs at all.
        visible: true,
        live_view: {PhoenixKitDashboards.Web.PlacesLive, :index}
      },
      # The widget kit (every component at fixed box sizes, light and dark).
      # Static, so it too precedes the dynamic "dashboards/:uuid" below.
      %Tab{
        id: :admin_dashboards_kit,
        label: "Widget kit",
        gettext_backend: PhoenixKitDashboards.Gettext,
        gettext_domain: "default",
        path: "dashboards/kit",
        priority: 652,
        level: :admin,
        permission: "dashboards.manage",
        parent: :admin_dashboards,
        visible: false,
        live_view: {PhoenixKitDashboards.Web.KitLive, :index}
      },
      # The per-dashboard builder. Dynamic :uuid segment is spliced verbatim
      # into the generated route.
      %Tab{
        id: :admin_dashboards_builder,
        label: "Dashboard Builder",
        gettext_backend: PhoenixKitDashboards.Gettext,
        gettext_domain: "default",
        path: "dashboards/:uuid",
        priority: 653,
        level: :admin,
        permission: @module_key,
        parent: :admin_dashboards,
        visible: false,
        live_view: {PhoenixKitDashboards.Web.BuilderLive, :edit}
      }
    ]
  end

  # Paths reach the matcher normalised (URL prefix and locale stripped), so
  # this sees `/admin/dashboards/...`. A function rather than a module
  # attribute: a compiled Regex holds a reference and cannot be injected into
  # a function body (the same reason `phoenix_kit_projects` builds its list
  # matcher this way).
  defp slot_aware_match do
    {:regex, ~r{^/admin/dashboards(?!/places/)(/.*)?$}}
  end

  @doc """
  Pins every label this module declares as a gettext msgid.

  `permission_metadata/0` and `admin_tabs/0` declare their labels as plain
  string literals, so `mix gettext.extract` never sees this file —
  `PhoenixKit.Dashboard.Tab.localized_label/1` (and the permissions matrix'
  `PhoenixKit.Users.Permissions.localized_module_label/1`) translate them at
  render time through each declaration's `gettext_backend`/`gettext_domain`,
  but only if the msgid already exists in this module's own catalogue.

  Without this anchor, "Dashboards" happens to also appear as a literal
  `gettext("Dashboards")` call in `Web.DashboardsLive`'s page title — so it
  would stay in `default.pot` today, but only by coincidence (see
  `phoenix_kit_warehouse`'s `translatable_labels/0`, which hit exactly this
  trap). The other three tab labels have no such coincidental anchor at all.

  `dgettext_noop/2` registers the msgid and returns it unchanged — nothing
  here runs at request time.
  """
  @spec translatable_labels() :: [String.t()]
  def translatable_labels do
    [
      dgettext_noop("default", "Dashboards"),
      dgettext_noop("default", "New Dashboard"),
      dgettext_noop("default", "Dashboard Settings"),
      dgettext_noop("default", "Dashboard Builder"),
      dgettext_noop("default", "Places"),
      dgettext_noop("default", "Widget kit"),
      dgettext_noop("default", "Manage shared dashboards and places"),
      dgettext_noop(
        "default",
        "Create, edit and delete dashboards everyone sees, and choose which dashboard each place shows"
      )
    ]
  end

  @impl PhoenixKit.Module
  def css_sources, do: [:phoenix_kit_dashboards]

  # The grid is server-rendered; the module hooks in this bundle are progressive
  # enhancement on top (DashboardGridDrag / DashboardCatalogDrag / DashboardResize /
  # DashboardFreeDrag / the fit + fullscreen helpers — see the
  # bundle header and AGENTS.md "The grid").
  @impl PhoenixKit.Module
  def js_sources do
    [
      %{
        app: :phoenix_kit_dashboards,
        file: "static/assets/phoenix_kit_dashboards.js",
        global: "PhoenixKitDashboardsHooks"
      }
    ]
  end

  @impl PhoenixKit.Module
  def get_config do
    %{
      enabled: enabled?(),
      widget_count: length(PhoenixKitDashboards.Registry.list())
    }
  rescue
    _ -> %{enabled: false}
  end

  # ── Widget provider ────────────────────────────────────────────────

  @doc """
  This module's own widgets, exposed through the **same** `phoenix_kit_widgets/0`
  contract every other module uses (see the "Exposing widgets" section above), so
  the Registry discovers them uniformly — the built-ins are a live worked example
  of the contract, not a special-cased internal path.
  """
  @spec phoenix_kit_widgets() :: [map()]
  def phoenix_kit_widgets, do: PhoenixKitDashboards.Widgets.builtin()

  # ── Slot provider ──────────────────────────────────────────────────

  @doc """
  The places THIS module offers, through the same duck-typed
  `phoenix_kit_dashboard_slots/0` contract any module uses (see
  `PhoenixKitDashboards.Slot`).

  Only one: the **admin home**. Core's `/admin` landing belongs to core, not to
  a module, so this package declares the place and core asks
  `admin_home_dashboard/1` whether anything fills it — a module never reaches
  into core's page, and core keeps no dependency on this package.

  `cardinality: :many` because the owner asked for several home boards ("Site
  health", "User activity", "Sales") shown as tabs, and `chrome: :view`
  because the home is a landing, not a workspace — editing happens in the
  builder.
  """
  @spec phoenix_kit_dashboard_slots() :: [map()]
  def phoenix_kit_dashboard_slots do
    [
      %{
        key: "core.admin_home",
        # Our own strings, so our own backend — the same rule every provider
        # follows. Without it this slot's name rendered English in every
        # locale, which is exactly the trap the sibling modules' declarations
        # avoid. The noop anchors keep both msgids in `default.pot`.
        name: gettext_noop("Admin home"),
        description: gettext_noop("The first page you see after signing in"),
        gettext_backend: PhoenixKitDashboards.Gettext,
        gettext_domain: "default",
        icon: "hero-home",
        surface: :admin_home,
        cardinality: :many,
        allow_personal: true,
        chrome: :view,
        priority: 10
      }
    ]
  end

  @doc """
  The dashboards to render on `/admin` for this viewer, and which audience rule
  won.

  Core calls this duck-typed (`Code.ensure_loaded?` + `function_exported?`), so
  `/admin` keeps working untouched when this module is absent or disabled — and
  falls back to its own built-in overview whenever the answer is empty. That
  fallback is the reason an optional module can own the landing page at all.
  """
  @spec admin_home_dashboards(map() | nil) :: {atom(), [struct()]}
  def admin_home_dashboards(scope) do
    if enabled?() do
      PhoenixKitDashboards.Placements.resolve("core.admin_home", scope)
    else
      {:none, []}
    end
  rescue
    _ -> {:none, []}
  catch
    :exit, _ -> {:none, []}
  end

  # ── Project-extension provider ─────────────────────────────────────

  @doc """
  Project-extension catalog entry for the `phoenix_kit_projects` hub —
  duck-typed contract (no dependency on that package, no `@impl`): a
  read-only **Dashboard** tab rendering one linked SHARED dashboard
  (`config["dashboard_uuid"]`, picked from `project_dashboard_options/0`).
  """
  @spec phoenix_kit_project_extensions() :: [map()]
  def phoenix_kit_project_extensions do
    [
      %{
        key: "dashboards_board",
        name: "Dashboard",
        description: "Show a shared dashboard as a tab on this project",
        icon: "hero-squares-2x2",
        module_key: @module_key,
        default_enabled: false,
        tabs: [
          %{
            key: "dashboard",
            label: "Dashboard",
            icon: "hero-squares-2x2",
            lv: PhoenixKitDashboards.Web.ProjectDashboardLive
          }
        ],
        config_schema: [
          %{
            key: "dashboard_uuid",
            type: :select,
            label: "Shared dashboard",
            options: {__MODULE__, :project_dashboard_options}
          }
        ],
        permission_actions: [:view]
      }
    ]
  end

  @doc """
  Options for the project-extension config picker: every SHARED
  (`scope == "system"`) dashboard, as `%{value:, label:}` — the only scope
  a project-wide tab may render (personal/role dashboards carry per-user
  visibility). `[]` when the table is unavailable.
  """
  @spec project_dashboard_options() :: [%{value: String.t(), label: String.t()}]
  def project_dashboard_options do
    PhoenixKitDashboards.Dashboards.list_system()
    |> Enum.map(&%{value: &1.uuid, label: &1.title})
  rescue
    _ -> []
  catch
    :exit, _ -> []
  end
end
