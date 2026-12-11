defmodule PhoenixKitDashboards.Widgets.CountdownWidgetTest do
  @moduledoc "The countdown: the time left until a moment, then the time since or a message."
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias PhoenixKitDashboards.Registry
  alias PhoenixKitDashboards.Widgets.CountdownWidget

  defp render_cd(settings, view \\ nil) do
    render_component(CountdownWidget,
      id: "cd",
      settings: settings,
      view: view,
      size: %{w: 12, h: 6},
      scope: nil,
      context: %{}
    )
  end

  defp wall(seconds_from_now) do
    DateTime.utc_now() |> DateTime.add(seconds_from_now) |> Calendar.strftime("%Y-%m-%dT%H:%M")
  end

  test "without a moment it is the frame's empty state" do
    assert render_cd(%{}) =~ "Set the date and time"
    assert render_cd(%{"target" => "next friday"}) =~ "Set the date and time"
    refute render_cd(%{}) =~ "pk-cd-digits"
  end

  test "a future moment counts down: the browser gets the wall time and its zone" do
    html =
      render_cd(%{"label" => "Launch", "target" => wall(3 * 86_400 + 600), "timezone" => "UTC"})

    assert html =~ "Launch"
    assert html =~ ~s(data-format="countdown")
    assert html =~ ~s(data-at-wall=")
    assert html =~ ~s(data-zone="UTC")
    refute html =~ "data-past"
    # The server's first paint already reads like the browser's.
    assert html =~ ~r/class="pk-lt-days">3 days </
    assert html =~ ~r/class="pk-lt-dshort">3d </
    assert html =~ "· UTC"
  end

  test "a moment in a fixed offset is placed by the server too" do
    # 2 hours ahead in UTC+2 is 2 hours ahead in UTC as well: no days.
    target =
      DateTime.utc_now()
      |> DateTime.add(2 * 3600 + 120 * 60)
      |> Calendar.strftime("%Y-%m-%dT%H:%M")

    html = render_cd(%{"target" => target, "timezone" => "UTC+2"})
    assert html =~ ~r/class="pk-lt-hm">0[12]:\d\d</
    assert html =~ ~r/class="pk-lt-days"><\/span>/
  end

  test "a past moment counts up, or shows the message" do
    past = wall(-3600)
    up = render_cd(%{"target" => past, "timezone" => "UTC"})
    assert up =~ "data-past"
    assert up =~ "pk-cd--count_up"
    assert up =~ "Time since"

    msg =
      render_cd(%{
        "target" => past,
        "timezone" => "UTC",
        "after" => "message",
        "message" => "Doors open"
      })

    assert msg =~ "pk-cd--message"
    assert msg =~ "Doors open"

    assert render_cd(%{"target" => past, "after" => "message"}) =~ "It&#39;s time!"
  end

  test "the catalog: a date-and-time field, two views" do
    widget = Registry.get("core.countdown")
    assert Enum.find(widget.settings_schema, &(&1.key == "target")).type == :datetime
    assert Enum.map(widget.views, & &1.key) == ["normal", "digital"]
    assert render_cd(%{"target" => wall(60)}, "digital") =~ "pk-cd--digital"
  end

  test "in the viewer's own zone the server does not guess: no paint, never past before the browser says" do
    html = render_cd(%{"target" => wall(-3600), "after" => "message"})
    refute html =~ "data-past"
    assert html =~ ~r/id="cd-cd-t"[^>]*><\/time>/
    # The moment's own wall time paints as given, whatever the zone.
    assert html =~ ~r/id="cd-at-t"[^>]*>\w{3} \d{1,2} \w+, \d{2}:\d{2}<\/time>/
  end

  test "a malformed settings value is no settings" do
    assert render_cd("bad") =~ "Set the date and time"
  end
end
