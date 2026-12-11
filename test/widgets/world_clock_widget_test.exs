defmodule PhoenixKitDashboards.Widgets.WorldClockWidgetTest do
  @moduledoc "The world clock: a row per place, made from the shared components."
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias PhoenixKitDashboards.Registry
  alias PhoenixKitDashboards.Widget
  alias PhoenixKitDashboards.Widgets.WorldClockWidget

  defp render_wc(overrides) do
    assigns =
      Keyword.merge(
        [id: "w", settings: %{}, view: nil, size: %{w: 14, h: 8}, scope: nil, context: %{}],
        overrides
      )

    render_component(WorldClockWidget, assigns)
  end

  defp defaults, do: Widget.default_settings(Registry.get("core.world_clock"))

  test "a new world clock shows you, London, New York and Tokyo" do
    html = render_wc(settings: defaults())
    assert length(Regex.scan(~r/class="pk-wc-row"/, html)) == 4
    assert html =~ "Your time"
    assert html =~ ">London<"
    assert html =~ ~s(data-zone="Asia/Tokyo")
    # Each place: its day and its lead over the viewer, both kept by the browser.
    assert html =~ ~s(data-format="day_rel")
    assert html =~ ~s(data-format="offset_diff")
    assert html =~ "hero-moon"
  end

  test "empty slots are left out and a repeated place shows once" do
    html =
      render_wc(
        settings: %{
          "city_1" => "Europe/Paris",
          "city_2" => "",
          "city_3" => "Europe/Paris",
          "city_4" => "UTC+3"
        }
      )

    assert length(Regex.scan(~r/class="pk-wc-row"/, html)) == 2
    assert html =~ ">Paris<"
    assert html =~ ">UTC+3<"
  end

  test "no places is the frame's empty state, saying what to do" do
    html = render_wc(settings: %{"city_1" => "", "city_2" => ""})
    assert html =~ "Pick places in the widget"
    refute html =~ "pk-wc-row"
  end

  test "a title, and a dial per place in the analog view" do
    html = render_wc(view: "analog", settings: Map.put(defaults(), "label", "Offices"))
    assert html =~ "Offices"
    assert length(Regex.scan(~r/phx-hook="DashboardClockFace"/, html)) == 4
  end

  test "the catalog offers six places, the first four filled" do
    widget = Registry.get("core.world_clock")
    keys = Enum.map(widget.settings_schema, & &1.key)
    assert Enum.filter(keys, &String.starts_with?(&1, "city_")) == WorldClockWidget.city_keys()
    assert defaults()["city_5"] == ""
    assert Enum.map(widget.views, & &1.key) == ["normal", "digital", "analog"]
  end
end
