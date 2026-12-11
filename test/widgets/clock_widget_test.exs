defmodule PhoenixKitDashboards.Widgets.ClockWidgetTest do
  @moduledoc """
  The clock, made from the shared components (2026-12-11): the browser keeps
  the time, the box's size decides what shows, a new clock shows the
  viewer's own time.
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias PhoenixKitDashboards.Registry
  alias PhoenixKitDashboards.Widgets.ClockWidget

  defp render_clock(overrides) do
    assigns =
      Keyword.merge(
        [id: "c", settings: %{}, view: nil, size: %{w: 12, h: 8}, scope: nil, context: %{}],
        overrides
      )

    render_component(ClockWidget, assigns)
  end

  test "a new clock shows the viewer's own time, unlabelled" do
    html = render_clock([])
    assert html =~ ~s(data-zone="local")
    refute html =~ "pk-clock-label"
  end

  test "every level of detail is rendered; the box's size decides what shows" do
    html = render_clock(settings: %{"timezone" => "Europe/Tallinn", "show_timezone" => true})

    for part <-
          ~w(pk-clock-label pk-lt-hm pk-lt-sec pk-clock-date-short pk-clock-date-long pk-clock-zone),
        do: assert(html =~ part, part)

    assert html =~ "pk-wf-body"
  end

  test "the label is the setting, else the city, UTC or the stored offset" do
    assert render_clock(settings: %{"timezone" => "Europe/Tallinn"}) =~ ">Tallinn<"
    assert render_clock(settings: %{"timezone" => "UTC"}) =~ ~r/pk-clock-label[^>]*>UTC</
    assert render_clock(settings: %{"timezone" => "UTC+2"}) =~ ">UTC+2<"
    assert render_clock(settings: %{"timezone" => "UTC", "label" => "Office"}) =~ ">Office<"
    # A zone outside the city list: its own name, never unlabelled.
    assert render_clock(settings: %{"timezone" => "Pacific/Chatham"}) =~ ">Chatham<"
    assert render_clock(settings: %{"timezone" => "America/Port_of_Spain"}) =~ ">Port of Spain<"
  end

  test "UTC or an offset is not named twice when the offset line shows" do
    for zone <- ["UTC", "UTC+2"] do
      html = render_clock(settings: %{"timezone" => zone, "show_timezone" => "true"})
      refute html =~ "pk-clock-label"
      assert html =~ "pk-clock-zone"
    end

    # A city keeps its name above its offset.
    html = render_clock(settings: %{"timezone" => "Europe/Tallinn", "show_timezone" => "true"})
    assert html =~ ">Tallinn<"
  end

  test "the offset line only when asked" do
    refute render_clock(settings: %{"timezone" => "UTC"}) =~ "pk-clock-zone"

    assert render_clock(settings: %{"timezone" => "UTC", "show_timezone" => "true"}) =~
             "pk-clock-zone"
  end

  test "views: monospace digital, a dial for analog, junk is normal" do
    assert render_clock(view: "digital") =~ "pk-clock--digital"

    analog = render_clock(view: "analog", settings: %{"timezone" => "UTC+3"})
    assert analog =~ ~s(phx-hook="DashboardClockFace")
    assert analog =~ ~s(data-offset="180")
    assert analog =~ ~r/--pk-h: [\d.]+; --pk-m: [\d.]+; --pk-s: [\d.]+;/
    assert length(Regex.scan(~r/class="pk-tick/, analog)) == 60

    assert render_clock(view: "<x>") =~ "pk-clock--normal"
  end

  test "the hour cycle is passed to the browser; automatic by default" do
    assert render_clock([]) =~ ~s(data-hour-cycle="auto")
    assert render_clock(settings: %{"format" => "12h"}) =~ ~s(data-hour-cycle="12h")
  end

  test "no server tick: the browser keeps the time" do
    assert Registry.get("core.clock").refresh_interval == nil
  end

  test "the timezone options are the zones' (own time and UTC first)" do
    assert [{_, "local"}, {"UTC", "UTC"} | _] = ClockWidget.timezone_options()
  end

  test "the seconds, date and dial-number options" do
    html = render_clock(settings: %{"seconds" => "always", "show_date" => "false"})
    assert html =~ "pk-clock--sec-always"
    assert html =~ "pk-clock--no-date"

    assert render_clock(settings: %{"seconds" => "never"}) =~ "pk-clock--sec-never"
    refute render_clock(settings: %{"seconds" => "junk"}) =~ "pk-clock--sec-"
    refute render_clock([]) =~ "pk-clock--no-date"

    numbered = render_clock(view: "analog", settings: %{"numbers" => true})
    assert numbered =~ "pk-clock-face--numbers"
    assert length(Regex.scan(~r/class="pk-numeral"/, numbered)) == 12
    refute render_clock(view: "analog") =~ "pk-numeral"
  end
end
