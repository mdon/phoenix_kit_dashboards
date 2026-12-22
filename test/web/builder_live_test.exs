defmodule PhoenixKitDashboards.Web.BuilderLiveTest do
  use PhoenixKitDashboards.LiveCase

  alias PhoenixKit.Users.Roles
  alias PhoenixKitDashboards.Dashboards
  alias PhoenixKitDashboards.Layout
  alias PhoenixKitDashboards.Paths

  defp sign_in(conn) do
    user = user_fixture()
    scope = fake_scope(user_uuid: user.uuid)
    {put_test_scope(conn, scope), user}
  end

  # The (single) widget's default-breakpoint grid placement / pixel geometry.
  defp grid(uuid), do: Layout.placement(hd(Dashboards.get(uuid).layout), "l1")
  defp pixel(uuid), do: Layout.pixel(hd(Dashboards.get(uuid).layout))

  # The active layout's config entry (cols/rows), post-persist.
  defp active_layout_entry(uuid) do
    d = Dashboards.get(uuid)
    Dashboards.layouts(d) |> Enum.find(&(&1["id"] == "l1"))
  end

  # Every rendered clock time (HH:MM:SS), in DOM order.
  defp clock_times(html) do
    ~r/(\d{2}:\d{2}:\d{2})/ |> Regex.scan(html) |> Enum.map(fn [_, t] -> t end)
  end

  describe "mount" do
    test "renders the builder header + widget catalog for an owned dashboard", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid, %{title: "Ops Board"})

      {:ok, view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      assert html =~ "Ops Board"

      # The catalog is a slide-over panel, always rendered but HIDDEN by default
      # (display none; the Widgets button toggles it client-side via JS.toggle,
      # so opening is instant — no server round-trip to test here). Built-ins
      # are grouped under a provider section.
      assert html =~ ~r/id="dashboard-catalog"[^>]*style="display: none"/
      assert html =~ "Widget catalog"
      assert html =~ "Built-in"
      assert html =~ "Clock"
      assert html =~ "Note"
      assert html =~ "Module stats"
      # It overlays the grid rather than squeezing it (absolute positioning).
      assert html =~ ~r/id="dashboard-catalog"[^>]*class="[^"]*absolute/
      # Both the toolbar button and the in-panel X are client-side commands.
      assert view |> element("#dashboard-catalog-toggle") |> render() =~ "phx-click"
    end

    test "redirects to the index with a flash when the dashboard is missing", %{conn: conn} do
      {conn, _user} = sign_in(conn)

      assert {:error, {:live_redirect, %{to: to, flash: flash}}} =
               live(conn, "/en/admin/dashboards/#{Ecto.UUID.generate()}")

      assert to == Paths.index()
      assert flash["error"] =~ "Dashboard not found."
    end

    test "denies access to another user's personal dashboard", %{conn: conn} do
      {conn, _user} = sign_in(conn)
      other = user_fixture()
      foreign = fixture_dashboard(other.uuid, %{title: "Private"})

      assert {:error, {:live_redirect, %{to: to, flash: flash}}} =
               live(conn, "/en/admin/dashboards/#{foreign.uuid}")

      assert to == Paths.index()
      assert flash["error"] =~ "do not have access"
    end
  end

  describe "add_widget" do
    test "persists a widget instance and logs it (outcome verified in the DB)", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid, %{title: "Grid"})

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      render_click(view, "add_widget", %{"key" => "core.note"})

      reloaded = Dashboards.get(dashboard.uuid)
      assert [%{"widget_key" => "core.note"}] = reloaded.layout

      assert_activity_logged("dashboard.widget_added",
        actor_uuid: user.uuid,
        resource_uuid: dashboard.uuid,
        metadata_has: %{"widget_key" => "core.note"}
      )
    end

    test "add_widget_at drops a catalog drag at the given cell (grid)", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      html = render_hook(view, "add_widget_at", %{"key" => "core.note", "x" => 6, "y" => 3})

      # Exactly the cell it was dropped on (free placement).
      assert [inst] = Dashboards.get(dashboard.uuid).layout
      assert %{"x" => 6, "y" => 3} = Layout.placement(inst, "l1")
      assert html =~ ~s(grid-column: 7 / span)
      assert html =~ ~s(grid-row: 4 / span)
    end

    test "add_widget_px drops a catalog drag at exact px (pixel dashboard)", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid, %{config: %{"type" => "pixel"}})

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      render_hook(view, "add_widget_px", %{"key" => "core.note", "fx" => 320, "fy" => 260})

      assert [inst] = Dashboards.get(dashboard.uuid).layout
      assert %{"fx" => 320, "fy" => 260} = Layout.pixel(inst)
    end

    test "an unknown widget key on a catalog drop flashes instead of crashing", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      html = render_hook(view, "add_widget_at", %{"key" => "nope.gone", "x" => 0, "y" => 0})

      assert html =~ "Could not add widget."
      assert Dashboards.get(dashboard.uuid).layout == []
    end

    test "catalog entries carry the drag-out contract (hook + key + default size)", %{
      conn: conn
    } do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)

      {:ok, _view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      assert html =~ ~s(phx-hook="DashboardCatalogDrag")
      assert html =~ ~s(data-widget-key="core.note")
    end
  end

  describe "grid (Phoenix-first / cell placement)" do
    test "an empty grid dashboard still renders the surface and its guides", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)

      {:ok, view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      # The grid pane renders even with zero widgets (hint floats over it)...
      assert html =~ ~s(id="dashboard-grid")
      assert html =~ "Add widgets from the panel"
      # ...with its guides on by default (they show the field's extent), and
      # the Show-grid toggle works on an empty board too.
      assert html =~ "radial-gradient"
      refute render_click(view, "toggle_grid_lines", %{}) =~ "radial-gradient"
    end

    test "the Show-grid toggle renders cell guides (on by default while editing)", %{
      conn: conn
    } do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")

      # On by default: they show the extent of the field being edited (Max's
      # boss, 2026-12-01: "it wasn't clear that the whole field is filled up").
      # A CSS dot lattice — a column's width across, a real 25px row down —
      # with zero extra DOM.
      {:ok, view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      assert html =~ "radial-gradient"
      assert html =~ "background-size: calc(100% / 64) var(--pk-row, 25px)"

      refute render_click(view, "toggle_grid_lines", %{}) =~ "radial-gradient"
      assert render_click(view, "toggle_grid_lines", %{}) =~ "radial-gradient"
    end

    # Max's boss, 2026-12-01: the fixed-screen artboard shrank (text cut
    # mid-row) or floated with "lots of space around it".
    test "the board fills the width, rows are a real 25px, spare rows give drop room", %{
      conn: conn
    } do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => note}] = dashboard.layout
      {:ok, dashboard} = Dashboards.resize_widget(dashboard, note, "l1", 16, 20)

      {:ok, view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # The size's own height (Computer: 30 rows of 25px), not the widget's
      # extent plus a growing band; columns divide the width.
      assert html =~ ~s(data-row-px="25")
      assert html =~ "grid-template-columns: repeat(64, minmax(0, 1fr))"
      assert html =~ "grid-template-rows: repeat(30, var(--pk-row, 25px))"

      # A drop low on the board does not make it taller (Max, 2026-12-13).
      html = render_hook(view, "move_widget_grid", %{"id" => note, "x" => 0, "y" => 8})
      assert html =~ "grid-template-rows: repeat(30, var(--pk-row, 25px))"

      # Rows is a setting; a widget lower than the asked height keeps the board that tall.
      html = render_change(view, "set_dims", %{"cols" => "64", "rows" => "48"})
      assert html =~ "grid-template-rows: repeat(48, var(--pk-row, 25px))"
      html = render_change(view, "set_dims", %{"cols" => "64", "rows" => "10"})
      assert html =~ "grid-template-rows: repeat(28, var(--pk-row, 25px))"
      refute html =~ "pk-grid-scale-canvas"

      # The phone is its own size now (a tab), not a one-column stack.
      refute html =~ "@container pkboard (max-width: 639px)"
      assert html =~ "--pk-h: 20;"

      # The whole card is the drag handle; the controls are an overlay pill.
      assert html =~ ~r/class="sortable-item[^"]*pk-drag-handle/
      assert html =~ "pk-widget-chrome absolute right-1 top-1"
    end

    test "renders the server grid with the cell-drag hook, not gridstack", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")

      {:ok, _view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      assert html =~ ~s(phx-hook="DashboardGridDrag")
      assert html =~ "sortable-item"
      # gridstack is gone (the old `DashboardGrid` hook — not `DashboardGridFit`).
      refute html =~ "grid-stack"
      refute html =~ ~s(phx-hook="DashboardGrid")
    end

    test "opens instantly on the first layout — no detection, no loading state", %{
      conn: conn
    } do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")

      {:ok, _view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      # The grid renders immediately (legacy default layout: Desktop 12 cols),
      # editable, with the fit + drag + resize hooks in place.
      refute html =~ "loading-spinner"
      refute html =~ "DashboardBreakpoint"
      assert html =~ ~s(data-cols="64")
      assert html =~ "DashboardGridFit"
      assert html =~ ~s(phx-hook="DashboardGridDrag")
      assert html =~ ~s(phx-hook="DashboardResize")
      # The size tabs (Computer, iPad, Phone) + the add button + Tidy up.
      assert html =~ "Computer" and html =~ "iPad" and html =~ "Phone"
      assert html =~ ~s(phx-click="add_layout")
      assert html =~ ~s(phx-click="tidy_layout")
      # Catalog starts hidden.
      assert html =~ ~r/id="dashboard-catalog"[^>]*style="display: none"/
    end

    test "Screens: show a custom size automatically, from its width; Tidy up; Reset", %{
      conn: conn
    } do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => note}] = dashboard.layout
      {:ok, dashboard, entry} = Dashboards.add_layout(dashboard, "l1")

      {:ok, view, _html} =
        live(conn, "/en/admin/dashboards/#{dashboard.uuid}?layout=#{entry["id"]}")

      # Ticked with no width yet: never 0 (that would take phones from Phone).
      render_change(view, "set_screen", %{"auto" => "true", "width" => ""})

      assert %{"min_width" => 1920} =
               Dashboards.get_layout(Dashboards.get(dashboard.uuid), entry["id"])

      render_change(view, "set_screen", %{
        "auto" => "true",
        "min_width" => "2400",
        "width" => "1280"
      })

      assert %{"min_width" => 2400, "width" => 1280} =
               Dashboards.get_layout(Dashboards.get(dashboard.uuid), entry["id"])

      # Unticked: only when chosen.
      render_change(view, "set_screen", %{"width" => "1280"})

      assert %{"min_width" => nil} =
               Dashboards.get_layout(Dashboards.get(dashboard.uuid), entry["id"])

      render_hook(view, "move_widget_grid", %{"id" => note, "x" => 0, "y" => 12})

      assert %{"y" => 12} =
               Dashboards.resolve_placement(Dashboards.get(dashboard.uuid), note, entry["id"])

      render_click(view, "tidy_layout", %{})

      assert %{"y" => 0} =
               Dashboards.resolve_placement(Dashboards.get(dashboard.uuid), note, entry["id"])

      render_click(view, "reset_layout", %{})
      refute get_in(hd(Dashboards.get(dashboard.uuid).layout), ["bp", entry["id"]])
    end

    test "the ?layout= deep link opens that layout; unknown ids fall back", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      {:ok, dashboard, entry} = Dashboards.add_layout(dashboard, "l1")
      {:ok, dashboard} = Dashboards.rename_layout(dashboard, entry["id"], "Wall TV")
      {:ok, dashboard} = Dashboards.set_grid_dims(dashboard, entry["id"], 65, 36)

      {:ok, _view, html} =
        live(conn, "/en/admin/dashboards/#{dashboard.uuid}?layout=#{entry["id"]}")

      assert html =~ ~s(data-cols="65")

      {:ok, _view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}?layout=ghost")
      assert html =~ ~s(data-cols="64")
    end

    test "layout tabs: add creates + activates + enters rename mode; rename and delete work",
         %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # "+" creates a copy of the active layout and drops into rename mode.
      html = render_click(view, "add_layout", %{})
      assert html =~ "Size 1"
      assert html =~ ~s(phx-submit="rename_layout")

      new_id =
        Dashboards.get(dashboard.uuid) |> Dashboards.layouts() |> List.last() |> Map.get("id")

      # Rename commits and leaves rename mode.
      html = render_submit(view, "rename_layout", %{"id" => new_id, "name" => "Portrait"})
      assert html =~ "Portrait"
      refute html =~ ~s(phx-submit="rename_layout")

      # Deleting the active layout falls back to the first one.
      html = render_click(view, "delete_layout", %{"id" => new_id})
      refute html =~ "Portrait"
      assert html =~ ~s(data-cols="64")

      # The last layout is protected.
      render_click(view, "delete_layout", %{"id" => "tablet"})
      render_click(view, "delete_layout", %{"id" => "phone"})
      html = render_click(view, "delete_layout", %{"id" => "l1"})
      assert html =~ "at least one layout"

      # Hostile ids are no-ops.
      assert render_click(view, "set_layout", %{"id" => "ghost"}) =~ ~s(data-cols="64")
    end

    test "reorder_widgets event persists the new order", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.clock")
      [a, b] = Enum.map(dashboard.layout, & &1["id"])

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      render_hook(view, "reorder_widgets", %{"ordered_ids" => [b, a], "moved_id" => b})

      # Reorder writes per-breakpoint `pos`; the render order comes from resolve_items.
      ordered =
        Dashboards.resolve_items(Dashboards.get(dashboard.uuid), "l1")
        |> Enum.map(fn {i, _} -> i["id"] end)

      assert ordered == [b, a]
    end

    test "move_widget_grid places a widget at an explicit cell (drag hook)", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.clock")
      [%{"id" => a}, %{"id" => b}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # Dropped at row 10 in column 2, clear of the clock (16..28 × 0..8):
      # the note stays exactly there.
      html = render_hook(view, "move_widget_grid", %{"id" => a, "x" => 2, "y" => 10})
      saved = Dashboards.get(dashboard.uuid)

      assert %{"x" => 2, "y" => 10} = Dashboards.resolve_placement(saved, a, "l1")
      assert %{"y" => 0} = Dashboards.resolve_placement(saved, b, "l1")
      assert html =~ ~s(grid-column: 3 / span)
      assert html =~ ~s(grid-row: 11 / span)

      # Dropping the clock onto the note is never refused (Max's boss,
      # 2026-12-01): the clock takes the spot and the note moves below it.
      render_hook(view, "move_widget_grid", %{"id" => b, "x" => 2, "y" => 8})
      saved = Dashboards.get(dashboard.uuid)
      assert %{"x" => 2, "y" => 8} = Dashboards.resolve_placement(saved, b, "l1")
      assert %{"x" => 2, "y" => 16} = Dashboards.resolve_placement(saved, a, "l1")
    end

    test "resize_widget_to sets an absolute span (corner-drag), clamped", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => id}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      render_hook(view, "resize_widget_to", %{"id" => id, "w" => 8, "h" => 5})
      assert %{"w" => 8, "h" => 5} = grid(dashboard.uuid)

      # An out-of-range span is clamped (columns, the grid's row cap), never
      # persisted raw.
      render_hook(view, "resize_widget_to", %{"id" => id, "w" => 999, "h" => 999})
      %{"w" => w, "h" => h} = grid(dashboard.uuid)
      assert w <= 64 and h <= 160
    end

    test "each widget card carries the resize hook + min/max bounds for the drag", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")

      {:ok, _view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      assert html =~ ~s(phx-hook="DashboardResize")
      assert html =~ "pk-resize-handle"
      assert html =~ ~s(data-min-w=)
      assert html =~ ~s(data-max-w=)
      assert html =~ ~s(data-min-h=)
      assert html =~ ~s(data-max-h=)
      # The ± steppers are gone (corner-drag + Settings modal replace them).
      refute html =~ ~s(phx-click="resize_widget")
    end

    test "free-mode resize stores absolute px size (fw/fh), clamped to a sane range", %{
      conn: conn
    } do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid, %{config: %{"type" => "pixel"}})
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => id}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      render_hook(view, "resize_widget_to", %{"id" => id, "fw" => 350, "fh" => 220})
      assert %{"fw" => 350, "fh" => 220} = pixel(dashboard.uuid)

      # Out-of-range px is clamped to [60, 4000] — no grid, no snap.
      render_hook(view, "resize_widget_to", %{"id" => id, "fw" => 10, "fh" => 99_999})
      assert %{"fw" => 60, "fh" => 4000} = pixel(dashboard.uuid)
    end

    test "a garbage resize span is ignored, not snapped to the minimum", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => id}] = dashboard.layout
      before = grid(dashboard.uuid)

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      render_hook(view, "resize_widget_to", %{"id" => id, "w" => "junk", "h" => "0"})

      assert grid(dashboard.uuid) == before
    end
  end

  describe "dashboard type (fixed at creation)" do
    test "a grid dashboard renders the grid, no mode toggle", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid, %{config: %{"type" => "grid"}})
      {:ok, _} = Dashboards.add_widget(dashboard, "core.note")

      {:ok, _view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      assert html =~ ~s(phx-hook="DashboardGridDrag")
      assert html =~ "Grid"
      # Type is fixed at creation — no grid/free toggle.
      refute html =~ ~s(phx-click="set_mode")
    end

    test "a pixel dashboard renders the free canvas — no Layout bar, no zoom, no layout tabs",
         %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid, %{config: %{"type" => "pixel"}})
      {:ok, _} = Dashboards.add_widget(dashboard, "core.note")

      {:ok, _view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      assert html =~ ~s(phx-hook="DashboardFreeFit")
      # Parity with grid where it matters, minus what pixel doesn't need.
      refute html =~ ~s(phx-click="zoom")
      refute html =~ ~s(phx-click="set_bp")
      refute html =~ ~s(phx-hook="DashboardGridDrag")
      assert html =~ ~s(phx-hook="DashboardFullscreen")
      # Widgets can be overlapped deliberately: z-order controls in the bar.
      assert html =~ ~s(phx-click="restack_widget")
      assert html =~ "z-index: 0;"
    end

    test "restack_widget orders overlapping pixel widgets by z", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid, %{config: %{"type" => "pixel"}})
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.clock")
      [a, _b] = Enum.map(dashboard.layout, & &1["id"])

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      html = render_click(view, "restack_widget", %{"id" => a, "dir" => "front"})
      assert html =~ "z-index: 1;"

      reloaded = Dashboards.get(dashboard.uuid)
      assert Layout.pixel(hd(reloaded.layout))["z"] == 1
    end

    test "the settings modal X/Y inputs place a pixel widget (no-drag fallback)", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid, %{config: %{"type" => "pixel"}})
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => id}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      view |> element("button[phx-click='open_settings'][phx-value-id='#{id}']") |> render_click()

      view
      |> form("form[phx-submit='save_settings']", %{
        "fw" => "300",
        "fh" => "200",
        "fx" => "120",
        "fy" => "80"
      })
      |> render_submit()

      assert %{"fx" => 120, "fy" => 80, "fw" => 300, "fh" => 200} = pixel(dashboard.uuid)
    end

    test "move_widget_to places a widget at an absolute px position (drag hook)", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid, %{config: %{"type" => "pixel"}})
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => id}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      render_hook(view, "move_widget_to", %{"id" => id, "fx" => 237, "fy" => 191})

      # Exact px — no cell snapping.
      assert %{"fx" => 237, "fy" => 191} = pixel(dashboard.uuid)
    end

    test "free mode renders an absolute px canvas (data-free + left/top/width/height)", %{
      conn: conn
    } do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid, %{config: %{"mode" => "free"}})
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.module_stats")
      [%{"id" => id}] = dashboard.layout
      {:ok, _} = Dashboards.place_widget_px(dashboard, id, 140, 90)
      {:ok, _} = Dashboards.resize_widget_px(Dashboards.get(dashboard.uuid), id, 300, 200)

      {:ok, _view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # Absolute pixel placement — no CSS grid spans.
      assert html =~ ~s(data-free="true")
      assert html =~ "position: absolute; left: 140px; top: 90px; width: 300px; height: 200px;"
      refute html =~ "grid-column: 1 / span"

      # Fit-to-width scaffold: the fit hook + a logical canvas it scales.
      assert html =~ ~s(phx-hook="DashboardFreeFit")
      assert html =~ "pk-free-canvas"
      assert html =~ ~s(data-logical-width=)
      assert html =~ ~s(data-logical-height=)
      # Canvas starts hidden (revealed by the hook once scaled, so the unscaled
      # frame never flashes); a <noscript> keeps it visible without JS.
      assert html =~ "opacity: 0;"
      # The no-JS reveal is a pure-CSS delayed animation (a <noscript> style
      # would leak — morphdom livens noscript children after the LV connects).
      assert html =~ "pk-canvas-reveal"
      refute html =~ "<noscript>"
    end
  end

  describe "live refresh" do
    # A widget the server refreshes every second (the clock no longer does:
    # its browser keeps the time). Registered as a host provider here.
    setup do
      Application.put_env(:phoenix_kit_dashboards, :widget_providers, [
        PhoenixKitDashboards.Test.TickerWidget
      ])

      PhoenixKitDashboards.Registry.refresh()

      on_exit(fn ->
        Application.delete_env(:phoenix_kit_dashboards, :widget_providers)
        PhoenixKitDashboards.Registry.refresh()
      end)
    end

    test "a refresh tick re-renders live widgets without crashing", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "test.ticker")

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # Drive the periodic tick directly; the ticker must re-render live.
      send(view.pid, :refresh_tick)
      html = render(view)
      assert html =~ ~r/\d{2}:\d{2}:\d{2}/
    end

    test "the tick actually advances a live widget — clocks must not freeze", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "test.ticker")
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "test.ticker")

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # The due-time default must let the FIRST tick fire: monotonic `now` is a
      # large negative number on the BEAM, so a 0 default froze every live
      # widget forever (send_update never ran; both clocks stood still).
      before_times = clock_times(render(view))
      assert length(before_times) == 2

      # Cross a second boundary, then tick: BOTH clocks must show a new time.
      Process.sleep(1100)
      send(view.pid, :refresh_tick)
      after_times = clock_times(render(view))

      assert length(after_times) == 2
      assert Enum.all?(Enum.zip(before_times, after_times), fn {b, a} -> a != b end)
    end

    test "tab-visibility pause/resume are handled and don't crash the view", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "test.ticker")

      {:ok, view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # The visibility hook is wired on the builder root.
      assert html =~ ~s(id="dashboard-builder")
      assert html =~ ~s(phx-hook="DashboardVisibility")

      # Hidden → pause; visible → resume (snap-to-now). Both are handled here
      # (not swallowed by the mutation dispatcher) and keep the view alive.
      assert render_hook(view, "refresh_pause", %{}) =~ ~r/\d{2}:\d{2}:\d{2}/
      assert render_hook(view, "refresh_resume", %{}) =~ ~r/\d{2}:\d{2}:\d{2}/

      # A tick after resume still refreshes the ticker (loop restarted).
      send(view.pid, :refresh_tick)
      assert render(view) =~ ~r/\d{2}:\d{2}:\d{2}/
    end
  end

  describe "settings modal" do
    test "a :datetime field is a date-and-time input holding the wall time", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.countdown")
      [%{"id" => id}] = dashboard.layout

      # Seconds (not from the input itself) are shown as minutes: the input
      # steps in minutes and would block the form.
      {:ok, _} =
        Dashboards.update_widget_settings(dashboard, id, %{"target" => "2026-12-24T18:00:30"})

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      html =
        view
        |> element("button[phx-click='open_settings'][phx-value-id='#{id}']")
        |> render_click()

      assert html =~
               ~r/type="datetime-local"[^>]*name="settings\[target\]"|name="settings\[target\]"[^>]*type="datetime-local"/

      assert html =~ ~s(value="2026-12-24T18:00")
    end

    test "a stored value the select does not list is kept, not replaced by the first option",
         %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.clock")
      [%{"id" => id}] = dashboard.layout

      {:ok, _} =
        Dashboards.update_widget_settings(dashboard, id, %{"timezone" => "UTC+5:30"})

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      html =
        view
        |> element("button[phx-click='open_settings'][phx-value-id='#{id}']")
        |> render_click()

      assert html =~
               ~r/<option selected[^>]*value="UTC\+5:30"|<option[^>]*value="UTC\+5:30"[^>]*selected/
    end

    test "a setting for one view shows only in that view and survives the others (Max, 2026-12-21)",
         %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.clock")
      [%{"id" => id}] = dashboard.layout
      {:ok, _} = Dashboards.update_widget_settings(dashboard, id, %{"numbers" => true})

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      html =
        view
        |> element("button[phx-click='open_settings'][phx-value-id='#{id}']")
        |> render_click()

      # Not analog: no "Numbers on the dial" box, but its value rides along.
      refute html =~ ~r/type="checkbox"[^>]*name="settings\[numbers\]"/
      assert html =~ ~r/<input[^>]*type="hidden"[^>]*name="settings\[numbers\]"[^>]*value="true"/

      # Picking analog in the form shows it at once.
      html = view |> element("#widget-settings-form") |> render_change(%{"view" => "analog"})
      assert html =~ ~r/type="checkbox"[^>]*name="settings\[numbers\]"/

      # Saving in another view keeps the dial's numbers.
      view |> element("#widget-settings-form") |> render_change(%{"view" => "digital"})

      view
      |> form("#widget-settings-form", %{"view" => "digital"})
      |> render_submit()

      [inst] = Dashboards.get(dashboard.uuid).layout
      assert inst["settings"]["numbers"] in [true, "true"]
    end

    test "opens and saves settings + view through the UI", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.module_stats")
      [%{"id" => id}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      html =
        view
        |> element("button[phx-click='open_settings'][phx-value-id='#{id}']")
        |> render_click()

      assert html =~ "Widget settings"
      assert html =~ ~s(name="view")

      view
      |> form("form[phx-submit='save_settings']", %{
        "view" => "compact",
        "settings" => %{"module_key" => "dashboards"}
      })
      |> render_submit()

      # On the grid the view is a PER-LAYOUT setting: it lands on the active
      # layout's placement (designing the phone layout = choosing how widgets
      # look on the phone), never on the instance default.
      [inst] = Dashboards.get(dashboard.uuid).layout
      assert %{"settings" => %{"module_key" => "dashboards"}} = inst
      assert Layout.view(inst, "l1") == "compact"
      # The instance default (seeded at add time) is untouched.
      assert inst["view"] == "detailed"
    end

    test "cycle_view changes only the ACTIVE layout's view", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.clock")
      {:ok, dashboard, entry} = Dashboards.add_layout(dashboard, "l1")
      other = entry["id"]
      [%{"id" => id}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # Cycling on l1 (clock views: normal -> digital) overrides l1 only...
      render_click(view, "cycle_view", %{"id" => id})
      [inst] = Dashboards.get(dashboard.uuid).layout
      assert Layout.view(inst, "l1") == "digital"
      # ...the other layout still resolves to the instance default ("normal",
      # seeded at add time).
      assert Layout.view(inst, other) == "normal"

      # Cycling again continues from the LAYOUT's view (digital -> analog).
      render_click(view, "cycle_view", %{"id" => id})
      [inst] = Dashboards.get(dashboard.uuid).layout
      assert Layout.view(inst, "l1") == "analog"
      assert Layout.view(inst, other) == "normal"
    end

    test "save_settings without an open modal is a no-op (no write, no phantom activity)", %{
      conn: conn
    } do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => id, "settings" => settings}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # A double submit racing close_settings arrives with no settings_instance.
      render_hook(view, "save_settings", %{"settings" => %{"title" => "sneaky"}})

      assert [%{"id" => ^id, "settings" => ^settings}] = Dashboards.get(dashboard.uuid).layout
      refute_activity_logged("dashboard.widget_configured", resource_uuid: dashboard.uuid)
    end

    test "the Allow-smaller checkbox + a small size persist in ONE save", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.clock")
      [%{"id" => id}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      view |> element("button[phx-click='open_settings'][phx-value-id='#{id}']") |> render_click()

      # Opt out of the floor and shrink below it in the same submit — configure
      # (incl. the override) runs before the resize, so the drop applies.
      view
      |> form("form[phx-submit='save_settings']", %{
        "min_override" => "true",
        "w" => "1",
        "h" => "1"
      })
      |> render_submit()

      reloaded = Dashboards.get(dashboard.uuid)
      assert [%{"min_override" => true}] = reloaded.layout
      assert %{"w" => 1, "h" => 1} = Dashboards.resolve_placement(reloaded, id, "l1")
    end

    test "the Settings modal W×H inputs resize the widget (no-hook fallback)", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => id}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      view |> element("button[phx-click='open_settings'][phx-value-id='#{id}']") |> render_click()

      view
      |> form("form[phx-submit='save_settings']", %{"w" => "20", "h" => "10"})
      |> render_submit()

      assert %{"w" => 20, "h" => 10} = grid(dashboard.uuid)
    end

    test "on a PACKED placement the modal shows the resolved size (save doesn't shrink it)",
         %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => id}] = dashboard.layout
      {:ok, dashboard} = Dashboards.resize_widget(dashboard, id, "l1", 10, 5)
      # A second layout, then STRIP the widget's stored placement there so the
      # layout renders it packed-at-render (the modal must show the packed size).
      {:ok, dashboard, entry} = Dashboards.add_layout(dashboard, "l1")
      layout_id = entry["id"]

      {:ok, dashboard} =
        PhoenixKitDashboards.Dashboards.save_layout(
          dashboard,
          Enum.map(dashboard.layout, fn inst ->
            Map.update!(inst, "bp", &Map.delete(&1, layout_id))
          end)
        )

      # Without a stored placement the widget is derived from Computer (the
      # same 64 columns here, so the same 10x5).
      packed = Dashboards.resolve_placement(dashboard, id, layout_id)
      assert %{"w" => 10, "h" => 5} = packed

      {:ok, view, _html} =
        live(conn, "/en/admin/dashboards/#{dashboard.uuid}?layout=#{layout_id}")

      html =
        view
        |> element("button[phx-click='open_settings'][phx-value-id='#{id}']")
        |> render_click()

      # The modal shows the RESOLVED (packed) values, and saving them keeps
      # the placement exactly where/how it rendered.
      assert html =~ ~s(name="w") and html =~ ~s(value="#{packed["w"]}")

      view
      |> form("form[phx-submit='save_settings']", %{"w" => "16", "h" => "8"})
      |> render_submit()

      assert %{"w" => 16, "h" => 8} =
               Dashboards.resolve_placement(Dashboards.get(dashboard.uuid), id, layout_id)

      # The desktop layout kept its distinctive 10x5 — untouched by the edit.
      assert %{"w" => 10, "h" => 5} =
               Dashboards.resolve_placement(Dashboards.get(dashboard.uuid), id, "l1")
    end
  end

  describe "grid-size + hostile params (regression)" do
    test "set_dims resizes the active layout to explicit cols/rows", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      html = render_hook(view, "set_dims", %{"cols" => "50", "rows" => "30"})

      assert html =~ ~s(data-cols="50")
      assert %{"cols" => 50, "rows" => 30} = active_layout_entry(dashboard.uuid)
    end

    test "fit_screen converts screen px to cells (px / 25)", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      # 1920x1080 at a 25px cell → 77x43.
      render_hook(view, "fit_screen", %{"w" => 1920, "h" => 1080})

      assert %{"cols" => 77, "rows" => 43} = active_layout_entry(dashboard.uuid)
    end

    test "a crafted non-string view in save_settings doesn't crash the view", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.clock")
      [%{"id" => id}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      view |> element("button[phx-click='open_settings'][phx-value-id='#{id}']") |> render_click()

      # set_layout_view/4 requires a binary — a map/list view must be ignored,
      # not crash the LiveView.
      html = render_hook(view, "save_settings", %{"view" => %{"x" => 1}, "settings" => %{}})
      assert html =~ ~r/\d{2}:\d{2}:\d{2}/
      # The layout view is unchanged (still the seeded default).
      assert Layout.view(hd(Dashboards.get(dashboard.uuid).layout), "l1") == "normal"
    end

    test "spamming refresh_resume does not multiply the refresh loop or crash", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, _dashboard} = Dashboards.add_widget(dashboard, "core.clock")

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      for _ <- 1..5, do: render_hook(view, "refresh_resume", %{})

      # Still alive and the clock still renders.
      assert render(view) =~ ~r/\d{2}:\d{2}:\d{2}/
    end
  end

  describe "event authorization + hostile params" do
    defmodule GatedProvider do
      def phoenix_kit_widgets do
        [
          %{
            key: "gated.test",
            name: "Gated",
            component: PhoenixKitDashboards.Widgets.NoteWidget,
            # "dashboards" resolves via ModuleRegistry and enabled?/0 rescues
            # to false in the test env — a deterministically DENIED gate.
            module_key: "dashboards"
          }
        ]
      end
    end

    test "an event after losing access navigates away without mutating", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # Another admin re-scopes the dashboard to THEIR personal board.
      other = user_fixture()

      {:ok, _} =
        Dashboards.update(Dashboards.get(dashboard.uuid), %{
          scope: "personal",
          owner_user_uuid: other.uuid
        })

      assert {:error, {:live_redirect, %{to: to}}} =
               render_click(view, "add_widget", %{"key" => "core.note"})

      assert to =~ "/admin/dashboards"
      assert Dashboards.get(dashboard.uuid).layout == []
    end

    test "a crafted add of a widget the scope lacks is refused", %{conn: conn} do
      Application.put_env(:phoenix_kit_dashboards, :widget_providers, [GatedProvider])
      PhoenixKitDashboards.Registry.refresh()

      on_exit(fn ->
        Application.delete_env(:phoenix_kit_dashboards, :widget_providers)
        PhoenixKitDashboards.Registry.refresh()
      end)

      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      html = render_click(view, "add_widget", %{"key" => "gated.test"})

      assert html =~ "This widget is not available to you."
      assert Dashboards.get(dashboard.uuid).layout == []
    end

    test "open_settings with an unknown id is a no-op, not a render crash", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      html = render_click(view, "open_settings", %{"id" => "not-a-real-id"})
      refute html =~ "Widget settings"
    end

    test "removing the widget whose settings modal is open closes the modal", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => id}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      assert render_click(view, "open_settings", %{"id" => id}) =~ "Widget settings"

      html = render_click(view, "remove_widget", %{"id" => id})
      refute html =~ "Widget settings"
    end
  end

  describe "fullscreen display mode" do
    test "renders the display-mode CSS and the hideable widget chrome", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, _dashboard} = Dashboards.add_widget(dashboard, "core.note")

      {:ok, _view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # The Full-screen button fullscreens the canvas pane...
      assert html =~ ~s(phx-hook="DashboardFullscreen")
      # ...and these rules strip the edit chrome inside it (a clean TV display).
      assert html =~ ":fullscreen .pk-widget-chrome"
      assert html =~ "display: none !important"
      # The widget's edit bar carries the class those rules hide.
      assert html =~ "pk-widget-chrome"
      # Idle-cursor rule ships (the hook toggles pk-cursor-idle in fullscreen).
      assert html =~ ":fullscreen.pk-cursor-idle"
    end
  end

  describe "stale-session safety" do
    test "an external edit survives a mutation from an already-mounted session", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.clock")
      [%{"id" => clock}] = dashboard.layout

      # Session mounts with ONE widget in its assigns...
      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      # ...then ANOTHER session (here: the context directly) adds a widget.
      {:ok, _} = Dashboards.add_widget(Dashboards.get(dashboard.uuid), "core.note")

      # A mutation from the stale session must NOT clobber the external add —
      # every event re-fetches the dashboard before operating.
      render_click(view, "cycle_view", %{"id" => clock})

      fresh = Dashboards.get(dashboard.uuid)
      assert length(fresh.layout) == 2
      assert Layout.view(Enum.find(fresh.layout, &(&1["id"] == clock)), "l1") == "digital"
    end

    test "a dashboard deleted underneath the session exits cleanly", %{conn: conn} do
      {conn, user} = sign_in(conn)
      dashboard = fixture_dashboard(user.uuid)
      {:ok, dashboard} = Dashboards.add_widget(dashboard, "core.note")
      [%{"id" => id}] = dashboard.layout

      {:ok, view, _html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      {:ok, _} = Dashboards.delete(Dashboards.get(dashboard.uuid))

      # The next event navigates away instead of crashing on a nil dashboard.
      assert {:error, {:live_redirect, %{to: to}}} =
               render_click(view, "remove_widget", %{"id" => id})

      assert to =~ "/admin/dashboards"
    end
  end

  describe "role-scoped access (A1)" do
    test "a user with the role can open a role dashboard in the builder", %{conn: conn} do
      user = user_fixture()

      {:ok, role} = Roles.create_role(%{name: "Widgets-#{System.unique_integer([:positive])}"})

      conn = put_test_scope(conn, fake_scope(user_uuid: user.uuid, roles: [role.name]))

      {:ok, dashboard} =
        Dashboards.create(%{title: "Team Board", scope: "role", role_uuid: role.uuid})

      {:ok, _view, html} = live(conn, "/en/admin/dashboards/#{dashboard.uuid}")
      assert html =~ "Team Board"
    end

    test "a user without the role is denied", %{conn: conn} do
      {conn, _user} = sign_in(conn)

      {:ok, role} = Roles.create_role(%{name: "Other-#{System.unique_integer([:positive])}"})

      {:ok, dashboard} =
        Dashboards.create(%{title: "Secret", scope: "role", role_uuid: role.uuid})

      assert {:error, {:live_redirect, %{flash: flash}}} =
               live(conn, "/en/admin/dashboards/#{dashboard.uuid}")

      assert flash["error"] =~ "do not have access"
    end
  end
end
