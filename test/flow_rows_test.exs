defmodule PhoenixKitDashboards.FlowRowsTest do
  # How a size nobody arranged lays out the widgets it takes from Computer
  # (Max, 2026-12-21: on tim-dev's Orders overview every phone widget sat 12
  # of 16 columns wide, and iPad rows ended in an 8-column gap).
  use ExUnit.Case, async: true

  alias PhoenixKitDashboards.Dashboards

  defp span(w, h, min_w \\ 12), do: %{"w" => w, "h" => h, "min_w" => min_w}
  defp geo(ps), do: Enum.map(ps, &Map.take(&1, ["x", "y", "w"]))

  test "on a phone each widget gets a full-width row, the last one too" do
    out = Dashboards.flow_rows([span(12, 14), span(12, 14), span(12, 12)], 16, 0, true)

    assert geo(out) == [
             %{"x" => 0, "y" => 0, "w" => 16},
             %{"x" => 0, "y" => 14, "w" => 16},
             %{"x" => 0, "y" => 28, "w" => 16}
           ]
  end

  test "on an iPad two widgets share a row and fill it; a last one alone fills its row" do
    out = Dashboards.flow_rows([span(12, 14), span(12, 10), span(12, 12)], 32, 0, true)

    assert geo(out) == [
             %{"x" => 0, "y" => 0, "w" => 16},
             %{"x" => 16, "y" => 0, "w" => 16},
             %{"x" => 0, "y" => 14, "w" => 32}
           ]
  end

  test "spare columns are shared out from the left" do
    out = Dashboards.flow_rows([span(8, 4, 8), span(8, 4, 8), span(8, 4, 8), span(20, 4, 8)], 26)
    assert Enum.map(out, & &1["w"]) == [9, 9, 8, 26]
    assert Enum.map(out, & &1["x"]) == [0, 9, 18, 0]
  end

  test "a small widget alone on a board as wide as its source keeps its size" do
    assert [%{"x" => 0, "y" => 0, "w" => 10}] = Dashboards.flow_rows([span(10, 5, 8)], 64)
  end

  test "a last row too narrow for any widget fills the width anyway" do
    assert [%{"w" => 64}] = Dashboards.flow_rows([span(60, 5, 8)], 64)
  end

  test "rows start below what is already arranged; a hidden widget takes no room" do
    hidden = Map.put(span(12, 4), "hidden", true)
    out = Dashboards.flow_rows([span(12, 4), hidden, span(12, 6)], 24, 7)

    assert [
             %{"x" => 0, "y" => 7, "w" => 12},
             %{"x" => 0, "y" => 7, "hidden" => true},
             %{"x" => 12, "y" => 7, "w" => 12}
           ] = out
  end
end
