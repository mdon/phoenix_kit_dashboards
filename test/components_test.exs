defmodule PhoenixKitDashboards.ComponentsTest do
  @moduledoc "The shared widget components: the frame's states and live_time/1."
  use ExUnit.Case, async: true

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest

  alias PhoenixKitDashboards.Components

  defp frame(assigns), do: rendered_to_string(Components.frame(assigns))

  defp base(extra) do
    Map.merge(
      %{
        id: "f",
        label: nil,
        icon: nil,
        state: :ok,
        state_message: nil,
        class: nil,
        body_class: nil,
        inner_block: [],
        actions: [],
        footer: []
      },
      extra
    )
  end

  test "the frame's body is the pkw size container; a label row only with a label" do
    html = frame(base(%{label: "Orders"}))
    assert html =~ "pk-wf-body"
    assert html =~ "Orders"
    refute frame(base(%{})) =~ "pk-wf-head"
  end

  test "each state has its own placeholder, worded by state_message when given" do
    assert frame(base(%{state: :loading})) =~ "loading-dots"
    assert frame(base(%{state: :empty})) =~ "Nothing to show yet."
    assert frame(base(%{state: :denied})) =~ "hero-lock-closed"
    assert frame(base(%{state: :error})) =~ "hero-exclamation-triangle"
    assert frame(base(%{state: :empty, state_message: "No orders"})) =~ "No orders"
  end

  test "the footer belongs to the data: shown when it is there, not over a placeholder" do
    foot = [%{inner_block: fn _, _ -> "€0 open in all" end, __slot__: :footer, href: nil}]
    assert frame(base(%{footer: foot})) =~ "€0 open in all"
    refute frame(base(%{state: :denied, footer: foot})) =~ "€0 open in all"
  end

  # Through HEEx, as a widget calls it (it assigns, which needs the change
  # tracking HEEx provides).
  defp live_time(extra) do
    assigns = %{attrs: Map.merge(%{id: "t"}, extra)}
    rendered_to_string(~H"<Components.live_time {@attrs} />")
  end

  test "live_time carries its zone for the browser and protects its text from re-renders" do
    html = live_time(%{format: :time, zone: "Europe/Tallinn"})
    assert html =~ ~s(phx-hook="DashboardLiveTime")
    assert html =~ ~s(data-zone="Europe/Tallinn")
    assert html =~ ~s(data-format="time")
    assert html =~ ~s(phx-update="ignore")
    assert html =~ ~s(id="t-t")
    assert html =~ "pk-lt-hm"
    assert html =~ "pk-lt-sec"
  end

  test "a stored fixed offset travels as minutes, and the snapshot is shifted" do
    html = live_time(%{format: :offset, zone: "UTC+5:30"})
    assert html =~ ~s(data-zone="offset")
    assert html =~ ~s(data-offset="330")
    assert html =~ "GMT+5:30"

    expected = DateTime.utc_now() |> DateTime.add(-180, :second) |> Calendar.strftime("%H")
    assert live_time(%{format: :time, zone: "UTC-3"}) =~ expected
  end

  test "12-hour snapshots put the day period apart" do
    assert live_time(%{format: :time, zone: "UTC", hour_cycle: "12h"}) =~
             ~r/pk-lt-period[^>]*> (AM|PM)/

    refute live_time(%{format: :time, zone: "UTC", hour_cycle: "24h"}) =~ "pk-lt-period"
  end

  test "an unreadable zone is the viewer's own time" do
    assert live_time(%{format: :time, zone: "<script>"}) =~ ~s(data-zone="local")
  end

  test "offset labels" do
    assert Components.offset_label(0) == "GMT"
    assert Components.offset_label(120) == "GMT+2"
    assert Components.offset_label(-570) == "GMT-9:30"
  end

  test "a fixed instant travels to the browser: a DateTime as data-at, a wall time as data-at-wall" do
    at = ~U[2026-12-24 16:00:00Z]
    html = live_time(%{format: :relative, at: at})
    assert html =~ ~s(data-at="2026-12-24T16:00:00Z")
    refute html =~ "data-at-wall"

    wall = live_time(%{format: :datetime, zone: "UTC+2", at_wall: "2026-12-24T18:00"})
    assert wall =~ ~s(data-at-wall="2026-12-24T18:00")
    # The server's paint is that instant on the zone's wall clock.
    assert wall =~ "Thu 24 December, 18:00"
  end

  test "a countdown marks itself past, and the viewer-relative formats paint nothing" do
    past = DateTime.add(DateTime.utc_now(), -90)
    assert live_time(%{format: :countdown, at: past}) =~ "data-past"

    refute live_time(%{format: :countdown, at: DateTime.add(DateTime.utc_now(), 90)}) =~
             "data-past"

    assert live_time(%{format: :day_rel, zone: "Asia/Tokyo"}) =~ ~r/<time[^>]*><\/time>/
    assert live_time(%{format: :offset_diff, zone: "Asia/Tokyo"}) =~ ~r/<time[^>]*><\/time>/
  end

  test "wall times: only YYYY-MM-DDTHH:MM[:SS]" do
    assert Components.parse_wall("2026-12-24T18:00") == ~N[2026-12-24 18:00:00]
    assert Components.parse_wall("2026-12-24T18:00:30") == ~N[2026-12-24 18:00:30]
    assert Components.parse_wall("2026-12-24") == nil
    assert Components.parse_wall("2026-13-24T18:00") == nil
    assert Components.instant(nil, "2026-12-24T18:00", {:offset, 120}) == ~U[2026-12-24 16:00:00Z]
    assert Components.instant(nil, "2026-12-24T18:00", {:iana, "UTC"}) == ~U[2026-12-24 18:00:00Z]
    assert Components.instant(nil, nil, :local) == nil
  end
end
