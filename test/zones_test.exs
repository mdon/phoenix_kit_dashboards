defmodule PhoenixKitDashboards.ZonesTest do
  @moduledoc """
  What a stored clock zone means. Every value clocks ever stored keeps
  working (no migration); anything unreadable is the viewer's own time, never
  another place's.
  """
  use ExUnit.Case, async: true

  alias PhoenixKitDashboards.Zones

  test "the viewer's own, UTC and IANA names" do
    assert Zones.resolve("local") == :local
    assert Zones.resolve("UTC") == {:iana, "UTC"}
    assert Zones.resolve("Europe/Tallinn") == {:iana, "Europe/Tallinn"}

    assert Zones.resolve("America/Argentina/Buenos_Aires") ==
             {:iana, "America/Argentina/Buenos_Aires"}
  end

  test "stored fixed offsets, within real-world bounds" do
    assert Zones.resolve("UTC+2") == {:offset, 120}
    assert Zones.resolve("UTC-5:30") == {:offset, -330}
    assert Zones.resolve("UTC+14") == {:offset, 840}
    assert Zones.resolve("UTC-12") == {:offset, -720}
    assert Zones.resolve("UTC+14:30") == :local
    assert Zones.resolve("UTC+5:99") == :local
    assert Zones.resolve("UTC-13") == :local
  end

  test "anything unreadable is the viewer's own time" do
    for junk <- [nil, 123, "", "not a zone", "../../etc/passwd", "<script>"] do
      assert Zones.resolve(junk) == :local, inspect(junk)
    end
  end

  test "a curated zone has a city name; others do not" do
    assert Zones.city({:iana, "Europe/Tallinn"}) == "Tallinn"
    assert Zones.city({:iana, "Asia/Kolkata"}) == "Mumbai"
    assert Zones.city({:iana, "Antarctica/Troll"}) == nil
    assert Zones.city(:local) == nil
  end

  test "the options: own time and UTC first, cities grouped, stored offsets kept" do
    [{_own, "local"}, {"UTC", "UTC"} | rest] = Zones.options()
    groups = Map.new(rest)
    assert {"Tallinn", "Europe/Tallinn"} in groups["Europe"]
    assert {"UTC+2", "UTC+2"} in groups["Fixed offset (no daylight saving)"]

    # Every city resolves, and every label is in the catalog's anchors.
    strings = Zones.catalog_strings()

    for {group, list} <- rest, group != "Fixed offset (no daylight saving)" do
      assert group in strings

      for {city, zone} <- list do
        assert {:iana, ^zone} = Zones.resolve(zone)
        assert city in strings
      end
    end
  end
end
