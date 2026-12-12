defmodule PhoenixKitDashboards.SettleTest do
  @moduledoc """
  `Grid.settle/3` (free placement) and `Grid.pack_up/2` (Tidy up). The cases
  live in `test/js/settle_cases.json` so the JS preview (`settle` / `packUp`
  in the hook bundle, `test/js/settle.test.cjs`) is held to exactly the same
  answers.
  """
  use ExUnit.Case, async: true

  alias PhoenixKitDashboards.Grid

  @cases "test/js/settle_cases.json" |> File.read!() |> Jason.decode!()

  for %{"name" => name} = c <- @cases do
    @c c
    test "#{c["fn"]}: #{name}" do
      items = Enum.map(@c["items"], fn i -> {i["id"], Map.take(i, ~w(x y w h))} end)

      got =
        case @c["fn"] do
          "pack_up" -> Grid.pack_up(items, @c["cols"])
          "settle" -> Grid.settle(items, @c["cols"], @c["pinned"])
        end
        |> Enum.map(fn {id, p} -> Map.put(Map.take(p, ~w(x y w h)), "id", id) end)

      assert got == @c["expect"]
    end
  end

  defp random_boards(fun) do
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

      fun.(items, cols, Enum.random([nil | Enum.map(items, &elem(&1, 0))]), seed)
    end
  end

  test "settle never overlaps, keeps the pinned cell and never moves anything up" do
    random_boards(fn items, cols, pinned, seed ->
      settled = Grid.settle(items, cols, pinned)

      for {{id, p}, {_id, before}} <- Enum.zip(settled, items) do
        others = for {oid, q} <- settled, oid != id, do: q
        refute Grid.collides?(p["x"], p["y"], p["w"], p["h"], others), "overlap (seed #{seed})"
        assert p["y"] >= before["y"], "#{id} moved up (seed #{seed})"
        if id == pinned, do: assert(p["y"] == before["y"], "pinned moved (seed #{seed})")
      end
    end)
  end

  test "pack_up never overlaps and never leaves a widget floating over a hole" do
    random_boards(fn items, cols, _pinned, seed ->
      packed = Grid.pack_up(items, cols)

      for {id, p} <- packed do
        others = for {oid, q} <- packed, oid != id, do: q
        refute Grid.collides?(p["x"], p["y"], p["w"], p["h"], others), "overlap (seed #{seed})"

        assert p["y"] == 0 or Grid.collides?(p["x"], p["y"] - 1, p["w"], p["h"], others),
               "#{id} could rise (seed #{seed})"
      end
    end)
  end
end
