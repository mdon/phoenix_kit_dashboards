defmodule PhoenixKitDashboards.Web.AdminHomeLiveTest do
  @moduledoc """
  The dashboard half of core's `/admin`, embedded with `live_render/3`: it
  renders the board placed for everyone, reports nothing when the place is
  empty, and — skipping the live session's `on_mount` like every embedded
  view — restores the page's CSP nonces from its embed session.
  """
  use PhoenixKitDashboards.LiveCase, async: false

  alias PhoenixKitDashboards.Dashboards
  alias PhoenixKitDashboards.Placements
  alias PhoenixKitDashboards.Web.AdminHomeLive

  @slot "core.admin_home"

  setup do
    start_supervised!({Phoenix.PubSub, name: PhoenixKit.PubSub})

    on_exit(fn ->
      PhoenixKit.Settings.update_setting_with_module("dashboards_placements", "{}", "dashboards")
    end)

    :ok
  end

  defp mount_home(conn, viewer, extra_session \\ %{}) do
    live_isolated(conn, AdminHomeLive,
      session: Map.merge(%{"locale" => "en", "current_user_uuid" => viewer.uuid}, extra_session)
    )
  end

  defp place_shared_board do
    owner = user_fixture()

    {:ok, board} =
      Dashboards.create(%{title: "Company home", scope: "system", owner_user_uuid: owner.uuid})

    {:ok, _} = Placements.put(@slot, %{"audience" => "everyone", "dashboard_uuid" => board.uuid})
    board
  end

  test "an empty place renders no board", %{conn: conn} do
    {:ok, _view, html} = mount_home(conn, user_fixture())
    refute html =~ "<style"
  end

  test "the page's CSP nonce in the embed session lands on the inline <style> tags",
       %{conn: conn} do
    place_shared_board()

    {:ok, _view, html} =
      mount_home(conn, user_fixture(), %{"phoenix_kit_csp_nonces" => %{"style" => "st-home-1"}})

    assert html =~ ~s(<style nonce="st-home-1">)
    refute html =~ "<style>"
  end

  describe "the board's header (Max, 2026-12-21)" do
    import Phoenix.LiveViewTest, only: [render_component: 2]

    alias PhoenixKitDashboards.Web.SlotComponents

    defp header(board, scope, extra \\ %{}) do
      render_component(
        &SlotComponents.slot_header/1,
        Map.merge(
          %{
            slot: nil,
            dashboards: [board],
            active_index: 0,
            tier: :everyone,
            active: board,
            scope: scope,
            can_fork?: false,
            mine?: false,
            id_prefix: "pk-home-",
            active_layout: "auto"
          },
          extra
        )
      )
    end

    test "keeps the title, size and fullscreen; the rest is in the ⋮ menu" do
      board = place_shared_board()

      html =
        header(board, fake_scope(permissions: ["dashboards", "dashboards.manage"]), %{
          can_fork?: true
        })

      assert html =~ "Company home"
      assert html =~ "Fits the screen"
      assert html =~ ~s(id="pk-home-fullscreen-btn")

      [_, menu] = String.split(html, ~s(id="pk-home-board-menu"), parts: 2)

      for label <- ["Edit layout", "Change dashboard", "Make it mine", "All dashboards"] do
        assert menu =~ label
      end

      # No action buttons beside the title any more.
      refute html =~ "btn-outline"
    end

    test "a viewer who may change nothing gets no menu" do
      board = place_shared_board()
      html = header(board, fake_scope(roles: ["User"], permissions: []))

      assert html =~ "Company home"
      refute html =~ "pk-home-board-menu"
      refute html =~ "Edit layout"
    end
  end
end
