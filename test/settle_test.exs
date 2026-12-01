defmodule PhoenixKitDashboards.SettleTest do
  @moduledoc """
  `Grid.settle/3` — push and compact. The cases live in
  `test/js/settle_cases.json` so the JS preview (`settle` in the hook bundle,
  `test/js/settle.test.cjs`) is held to exactly the same answers.
  """
  use ExUnit.Case, async: true

  alias PhoenixKitDashboards.Grid

  @cases "test/js/settle_cases.json" |> File.read!() |> Jason.decode!()

  for %{"name" => name} = c <- @cases do
    @c c
    test "settle: #{name}" do
      items = Enum.map(@c["items"], fn i -> {i["id"], Map.take(i, ~w(x y w h))} end)

      got =
        items
        |> Grid.settle(@c["cols"], @c["pinned"])
        |> Enum.map(fn {id, p} -> Map.put(Map.take(p, ~w(x y w h)), "id", id) end)

      assert got == @c["expect"]
    end
  end

  test "settle never overlaps and never leaves a widget floating over a hole" do
    for seed <- 1..200 do
      :rand.seed(:exsss, {seed, seed * 7, seed * 13})
      cols = Enum.random([4, 12, 64])

      items =
        for i <- 1..Enum.random(1..9) do
          w = Enum.random(1..cols)

          {"w#{i}",
           %{
             "x" => Enum.random(0..(cols - w)),
             "y" => Enum.random(0..30),
             "w" => w,
             "h" => Enum.random(1..12)
           }}
        end

      pinned = Enum.random([nil | Enum.map(items, &elem(&1, 0))])
      settled = Grid.settle(items, cols, pinned)

      for {id, p} <- settled do
        others = for {oid, q} <- settled, oid != id, do: q
        refute Grid.collides?(p["x"], p["y"], p["w"], p["h"], others), "overlap (seed #{seed})"

        assert p["y"] == 0 or Grid.collides?(p["x"], p["y"] - 1, p["w"], p["h"], others),
               "#{id} could rise (seed #{seed})"
      end
    end
  end
end
