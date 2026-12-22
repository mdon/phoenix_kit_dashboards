defmodule PhoenixKitDashboards.ChartsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias PhoenixKitDashboards.Charts

  describe "stat/1" do
    test "a rise is good when up is good, bad when down is good, plain when neither" do
      html = fn extra ->
        render_component(
          &Charts.stat/1,
          Map.merge(%{label: "X", value: "5", delta_text: "words"}, extra)
        )
      end

      assert html.(%{delta: 3, better: :up}) =~ "pk-stat-delta--good"
      assert html.(%{delta: 3, better: :down}) =~ "pk-stat-delta--bad"
      assert html.(%{delta: 3, better: :none}) =~ "pk-stat-delta--plain"
      assert html.(%{delta: 0, better: :up}) =~ "pk-stat-delta--flat"
      refute html.(%{delta: 0, better: :up}) =~ "pk-stat-arrow"
    end

    test "colour is never the only signal: better/worse in words for screen readers" do
      html =
        render_component(&Charts.stat/1,
          label: "X",
          value: "5",
          delta: -2,
          better: :down,
          delta_text: "2 fewer"
        )

      assert html =~ ~r/class="sr-only">\s*\(better\)/
    end

    test "no comparison keeps the line with the note, never a made-up zero" do
      html = render_component(&Charts.stat/1, label: "X", value: "5", note: "No comparison yet")
      assert html =~ "No comparison yet"
      refute html =~ "pk-stat-arrow"
    end

    test "a short value is offered for narrow boxes only when it differs" do
      assert render_component(&Charts.stat/1, label: "X", value: "€1,594,547", short: "€1.6M") =~
               "pk-stat--short"

      refute render_component(&Charts.stat/1, label: "X", value: "9", short: "9") =~
               "pk-stat--short"
    end
  end

  describe "bars/1 and columns/1" do
    test "lengths are shares of the largest value, links are real links" do
      html =
        render_component(&Charts.bars/1,
          items: [
            %{key: 1, label: "A", value: 50, display: "50", href: "/a"},
            %{key: 2, label: "B", value: 100, display: "100"},
            %{key: 3, label: "C", value: 0, display: "0"}
          ]
        )

      assert html =~ "--v: 50.0%"
      assert html =~ "--v: 100.0%"
      assert html =~ "--v: 0%"
      assert html =~ ~s(href="/a")
    end

    test "stacked columns scale by their total; an empty segment is left out" do
      html =
        render_component(&Charts.columns/1,
          items: [
            %{
              key: 1,
              label: "Late",
              display: "4",
              tone: :bad,
              segments: [%{value: 3, color: "success"}, %{value: 1, color: "info"}]
            },
            %{
              key: 2,
              label: "W1",
              display: "2",
              segments: [%{value: 2, color: "success"}, %{value: 0, color: "info"}]
            }
          ]
        )

      assert html =~ "--v: 100.0%"
      assert html =~ "--v: 50.0%"
      assert html =~ "pk-col--bad"
      assert length(Regex.scan(~r/class="pk-col-seg"/, html)) == 3
    end
  end

  describe "line/1" do
    test "points sit over the centres of their labels and the values are in a table" do
      html =
        render_component(&Charts.line/1,
          x: [%{label: "Jan"}, %{label: "Feb"}],
          series: [%{label: "New", color: "primary", values: [5, 10], display: "10"}]
        )

      assert html =~ ~s(points="25.0,50.0 75.0,0.0")
      assert html =~ ~r/<table class="sr-only">/
      assert html =~ "<b>10</b>"
    end
  end

  test "a figure's trend runs edge to edge; a line chart's points sit over their slots" do
    assert Charts.points([0, 5, 10], 10, :edge) == "0.0,100.0 50.0,50.0 100.0,0.0"
    assert Charts.points([0, 10], 10) == "25.0,100.0 75.0,0.0"

    html = render_component(&Charts.stat/1, label: "L", value: "1", trend: [1, 2, 3])
    assert html =~ ~s(points="0.0,)
  end

  test "nice_max rounds a scale up to a readable step just above the data" do
    assert Charts.nice_max(0) == 1
    assert Charts.nice_max(7) == 8
    assert Charts.nice_max(42) == 50
    assert Charts.nice_max(110) == 120
    assert Charts.nice_max(230) == 250
    assert Charts.nice_max(1100) == 1200
  end

  test "theme colours only; unknown names are neutral" do
    assert Charts.color("success") == "var(--color-success)"
    assert Charts.color("hotpink") =~ "base-content"
    assert Charts.badge_color("badge-info") == "info"
    assert Charts.badge_color("badge-ghost") == "neutral"
  end
end
