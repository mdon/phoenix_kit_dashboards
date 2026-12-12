defmodule PhoenixKitDashboards.Grid do
  @moduledoc """
  Pure cell-placement math for **grid** dashboards.

  A grid widget occupies an explicit rectangle of cells — `x` (column, 0-based),
  `y` (row, 0-based), spanning `w`×`h` — on a layout's lattice. Widgets never
  overlap, and every write settles the layout (`settle/3`: the widget being
  placed keeps its cell, what it lands on moves down, and everything else stays
  where its owner put it — free placement; `pack_up/2` is the explicit "Tidy up"
  that floats everything up); these helpers are the single source of truth for what
  fits where, shared by every placement mutation and by the render-time
  resolution of layouts that predate explicit coordinates:

    * `collides?/5` — would a rectangle overlap any placed widget?
    * `first_free/4` — the first free rectangle in reading order (row-major).
    * `compact/2` — pack a list of spans into explicit cells in list order
      (legacy/derived layouts: "reflow + compact").
    * `settle/3` — resolve overlaps around the widget being placed (free
      placement): every grid write goes through it, and so does the render.
    * `pack_up/2` — float everything as high as it can go (the Tidy up action).
    * `fit_size/8` — the retired grow-until-blocked resize clamp (a resize now
      pushes its neighbours instead); kept as public API, unused here.

  Everything is integer cell math on plain string-keyed placement maps
  (`%{"x" => _, "y" => _, "w" => _, "h" => _}`) — no DOM, no DB. Stored `w`/`h`
  are coerced through `Lattice.to_int/2` before arithmetic, so a tampered/legacy
  JSONB span carrying a string or float can't raise `ArithmeticError`.
  """

  alias PhoenixKitDashboards.Lattice

  # The HARD row bound: placement scans never go past it and hostile
  # coordinates clamp to it. Matches the lattice dimension cap (a layout's
  # rows are 4..160).
  @max_rows 160

  @doc "The maximum row index + span extent a placement may reach."
  @spec max_rows() :: pos_integer()
  def max_rows, do: @max_rows

  @doc """
  Whether a `w`×`h` rectangle at `(x, y)` overlaps any of the `others` (their
  placement maps; entries without both `x` and `y` are ignored — they have no
  cells yet).
  """
  @spec collides?(integer(), integer(), pos_integer(), pos_integer(), [map()]) :: boolean()
  def collides?(x, y, w, h, others) do
    Enum.any?(others, fn p ->
      case {p["x"], p["y"]} do
        {ox, oy} when is_integer(ox) and is_integer(oy) ->
          # Floor to 1 like rendering / compact — a stored "0"/negative span
          # renders one cell wide, so collision must see at least one cell too
          # (else a zero-width span lets another widget pack into the same cell).
          ow = max(Lattice.to_int(p["w"], 1), 1)
          oh = max(Lattice.to_int(p["h"], 1), 1)
          x < ox + ow and ox < x + w and y < oy + oh and oy < y + h

        _ ->
          false
      end
    end)
  end

  @doc """
  The first `{x, y}` (reading order: row by row, left to right) where a `w`×`h`
  rectangle fits without overlapping `others`. Spans wider than the grid are
  handled by the caller (clamp first); `nil` if the grid is packed solid
  through `rows` (the caller's `below_all/1` fallback then stacks below the
  screenful — expected on a small/full layout, not "practically unreachable").
  `rows` defaults to `max_rows/0` for callers with no row bound of their own.
  """
  @spec first_free([map()], pos_integer(), pos_integer(), pos_integer(), pos_integer()) ::
          {non_neg_integer(), non_neg_integer()} | nil
  def first_free(others, w, h, cols, rows \\ @max_rows) do
    w = min(w, cols)
    max_y = min(rows, @max_rows) - h
    if max_y < 0, do: nil, else: Enum.find_value(0..max_y, &free_x_in_row(&1, others, w, h, cols))
  end

  defp free_x_in_row(y, others, w, h, cols) do
    Enum.find_value(0..(cols - w), fn x ->
      if collides?(x, y, w, h, others), do: nil, else: {x, y}
    end)
  end

  @doc """
  The first row below every placed widget — the non-overlapping fallback spot
  when a packing scan comes up empty (a grid solid through `max_rows/0`).
  """
  @spec below_all([map()]) :: non_neg_integer()
  def below_all(others) do
    others
    |> Enum.map(fn p ->
      case p["y"] do
        y when is_integer(y) -> y + max(Lattice.to_int(p["h"], 1), 1)
        _ -> 0
      end
    end)
    |> Enum.max(fn -> 0 end)
  end

  @doc """
  The cell `{x, y}` to drop a `w`×`h` rectangle onto `occupied`: the first free
  slot in reading order, or — when the grid is packed solid through `rows` —
  stacked directly below every placed widget (`below_all/1`). The single
  placement primitive shared by `compact/3`, `pack/4`, new-widget seeding, and
  render-time resolution (each previously re-spelled the same
  `first_free/5 || {0, below_all/1}`).
  """
  @spec slot([map()], pos_integer(), pos_integer(), pos_integer(), pos_integer()) ::
          {non_neg_integer(), non_neg_integer()}
  def slot(occupied, w, h, cols, rows) do
    first_free(occupied, w, h, cols, rows) || {0, below_all(occupied)}
  end

  @doc """
  Pack `placements` (their `w`/`h` spans, in list order) into explicit cells,
  each dropped at its `slot/5` **onto `occupied`** — the already-placed
  rectangles the packing must flow around (pass `[]` for a fresh grid). Spans
  are coerced through `Lattice.to_int/2` and clamped into the `cols`×`rows`
  screenful; the returned placements carry integer `"x"`/`"y"`/`"w"`/`"h"`.

  This is the seeded primitive behind render-time resolution
  (`Dashboards.resolve_designed`), which packs a layout's order-only widgets
  around the ones that already hold explicit cells. `compact/3` is the sibling
  fresh-grid packer — deliberately NOT this function, because it must **not**
  rewrite/clamp a caller's stored `h` (see its note).
  """
  @spec pack([map()], [map()], pos_integer(), pos_integer()) :: [map()]
  def pack(placements, occupied, cols, rows) do
    {packed, _occupied} =
      Enum.map_reduce(placements, occupied, fn p, occ ->
        w = min(max(Lattice.to_int(p["w"], 1), 1), cols)
        h = min(max(Lattice.to_int(p["h"], 1), 1), rows)
        {x, y} = slot(occ, w, h, cols, rows)
        placed = Map.merge(p, %{"x" => x, "y" => y, "w" => w, "h" => h})
        {placed, [placed | occ]}
      end)

    packed
  end

  @doc """
  Pack `placements` (their `w`/`h` spans, in list order) into explicit cells on
  a fresh `cols`-wide grid: each gets the first free rectangle in reading order
  (via `slot/5`), `w` clamped to the column count. Returns the placements with
  `"x"`/`"y"`/`"w"` set. `rows` defaults to `max_rows/0`; pass the layout's real
  row count so a full screenful falls back to `below_all/1` instead of packing
  past the visible bottom edge.

  The "reflow + compact" primitive behind widget reorder and duplicate-layout
  (sorted to reading order first by the caller). Unlike `pack/4` it does **not**
  rewrite or row-clamp a caller's stored `h` — it repacks already-resolved
  placements (`1 ≤ h ≤ rows`), so preserving `h` verbatim keeps a legacy/oversized
  span exactly where the old code stacked it rather than silently reshaping it.
  """
  @spec compact([map()], pos_integer(), pos_integer()) :: [map()]
  def compact(placements, cols, rows \\ @max_rows) do
    {packed, _occupied} =
      Enum.map_reduce(placements, [], fn p, occupied ->
        w = min(max(Lattice.to_int(p["w"], 1), 1), cols)
        h = max(Lattice.to_int(p["h"], 1), 1)
        {x, y} = slot(occupied, w, h, cols, rows)
        placed = p |> Map.put("x", x) |> Map.put("y", y) |> Map.put("w", w)
        {placed, [placed | occupied]}
      end)

    packed
  end

  @doc """
  Clamp a requested `req_w`×`req_h` resize of the widget anchored at `(x, y)` so
  it stays within the grid and **grows until blocked** — the nearest neighbour
  (any of `others`) or the grid edge stops it, instead of overlapping or
  rejecting the whole resize. Width is fitted first (at the current height
  `orig_h`), then height at the fitted width; the result never collides because
  the original placement doesn't.

  `bounds` are the widget type's `{min, max}` size maps; `rows` is the
  layout's own row count — a widget can never resize past the screenful's
  bottom edge.
  """
  @spec fit_size(
          integer(),
          integer(),
          integer(),
          integer(),
          pos_integer(),
          [map()],
          {pos_integer(), pos_integer()},
          {%{w: pos_integer(), h: pos_integer()}, %{w: pos_integer(), h: pos_integer()}}
        ) :: {pos_integer(), pos_integer()}
  def fit_size(x, y, req_w, req_h, orig_h, others, {cols, rows}, {min_size, max_size}) do
    # The grid edge caps even the type minimum: a widget parked against the
    # edge (min_override) must never grow past the screenful, so the fitting
    # floor is the available space when that's smaller than the min.
    floor_w = min(min(min_size.w, cols), max(cols - x, 1))
    floor_h = min(min_size.h, max(rows - y, 1))
    req_w = req_w |> max(floor_w) |> min(min(max_size.w, cols - x))
    req_h = req_h |> max(floor_h) |> min(min(max_size.h, rows - y))

    probe_h = min(orig_h, req_h)
    w = largest_fitting(req_w, floor_w, fn w -> not collides?(x, y, w, probe_h, others) end)
    h = largest_fitting(req_h, floor_h, fn h -> not collides?(x, y, w, h, others) end)
    {w, h}
  end

  defp largest_fitting(from, floor, fits?) do
    Enum.find(from..floor//-1, floor, fits?)
  end

  @doc """
  Settle a layout around the widget being placed — **free placement** (Max,
  2026-12-12: a clock dropped in the bottom-left corner must stay there, not
  float up to its neighbour).

  `items` are `{id, placement}` pairs. The widget named `pinned` (the one
  being dragged, resized or dropped in; `nil` for none) keeps the cell it was
  given, clamped into the columns. Every other widget, in reading order of
  its CURRENT cell (`y`, `x`, then its id), keeps its cell unless something
  already placed overlaps it; then it moves DOWN to the first free row in its
  own columns. Nothing ever moves up, so gaps the owner left stay —
  `pack_up/2` (Tidy up) closes them on request.

  Returns the pairs in the input order with integer `"x"`/`"y"`/`"w"`/`"h"`.
  Pure and deterministic: `priv/static/assets/phoenix_kit_dashboards.js`
  `settle` runs the same steps for the drag preview, and both are checked
  against the same cases (`test/js/settle_cases.json`), so what the preview
  shows is what the server stores.
  """
  @spec settle([{String.t(), map()}], pos_integer(), String.t() | nil) :: [{String.t(), map()}]
  def settle(items, cols, pinned \\ nil) when is_list(items) do
    {norm, pins, rest} = split_pinned(items, cols, pinned)
    placed = Enum.reduce(sort_reading(rest), pins, fn item, acc -> [sink(item, acc) | acc] end)
    in_input_order(norm, placed)
  end

  @doc """
  Pack a layout: every widget, in reading order, floats as high as it can in
  its own columns, so the board has no holes — the builder's **Tidy up**.
  Same contract as `settle/3` (and the JS `pack`, same shared cases).
  """
  @spec pack_up([{String.t(), map()}], pos_integer()) :: [{String.t(), map()}]
  def pack_up(items, cols) when is_list(items) do
    {norm, [], rest} = split_pinned(items, cols, nil)
    # Twice: a widget that rose past an earlier one changes the reading order.
    placed = Enum.reduce(sort_reading(rest), [], fn item, acc -> [rise(item, acc) | acc] end)
    floated = Enum.reduce(sort_reading(placed), [], fn item, acc -> [rise(item, acc) | acc] end)
    in_input_order(norm, floated)
  end

  # Each widget is tracked by its POSITION in `items`, so even duplicate ids
  # (tampered data) each keep their own cell.
  defp split_pinned(items, cols, pinned) do
    norm =
      items
      |> Enum.with_index()
      |> Enum.map(fn {{id, p}, i} -> {i, id, normalize(p, cols)} end)

    pin = pinned && Enum.find_value(norm, fn {i, id, _p} -> id == pinned && i end)
    {pins, rest} = Enum.split_with(norm, fn {i, _id, _p} -> i == pin end)
    {norm, pins, rest}
  end

  defp in_input_order(norm, placed) do
    by_index = Map.new(placed, fn {i, _id, p} -> {i, p} end)
    Enum.map(norm, fn {i, id, _p} -> {id, Map.fetch!(by_index, i)} end)
  end

  # Integer spans inside the columns; y never negative.
  defp normalize(p, cols) do
    w = p["w"] |> Lattice.to_int(1) |> max(1) |> min(cols)
    h = p["h"] |> Lattice.to_int(1) |> max(1) |> min(@max_rows)
    x = p["x"] |> Lattice.to_int(0) |> Lattice.clamp(0, cols - w)
    y = p["y"] |> Lattice.to_int(0) |> Lattice.clamp(0, @max_rows - h)
    Map.merge(p, %{"x" => x, "y" => y, "w" => w, "h" => h})
  end

  # Reading order; ties (only possible between overlapping input cells) by
  # id, then by position. Ids are compared as binaries — the JS compares
  # UTF-16 code units, which agree for the ASCII (UUID) ids layouts carry.
  defp sort_reading(items), do: Enum.sort_by(items, fn {i, id, p} -> {p["y"], p["x"], id, i} end)

  # The highest row in the widget's own columns where it overlaps nothing in
  # `placed`. That row is 0 or the bottom edge of a placed widget sharing its
  # columns (one row higher would still overlap that widget), and the
  # deepest such edge is always free — so trying those few rows, in order,
  # finds it without any row cap.
  defp rise({i, id, p}, placed) do
    others = Enum.map(placed, fn {_i, _id, q} -> q end)
    %{"x" => x, "w" => w, "h" => h} = p

    candidates =
      others
      |> Enum.filter(fn q -> q["x"] < x + w and x < q["x"] + q["w"] end)
      |> Enum.map(fn q -> q["y"] + q["h"] end)
      |> then(&[0 | &1])
      |> Enum.uniq()
      |> Enum.sort()

    y = Enum.find(candidates, fn y -> not collides?(x, y, w, h, others) end)
    {i, id, Map.put(p, "y", y)}
  end

  # The first row AT OR BELOW the widget's own where it overlaps nothing in
  # `placed`: its own row, or the bottom edge of a placed widget sharing its
  # columns (the deepest such edge is always free).
  defp sink({i, id, p}, placed) do
    others = Enum.map(placed, fn {_i, _id, q} -> q end)
    %{"x" => x, "y" => y0, "w" => w, "h" => h} = p

    candidates =
      others
      |> Enum.filter(fn q -> q["x"] < x + w and x < q["x"] + q["w"] end)
      |> Enum.map(fn q -> q["y"] + q["h"] end)
      |> Enum.filter(&(&1 > y0))
      |> then(&[y0 | &1])
      |> Enum.uniq()
      |> Enum.sort()

    y = Enum.find(candidates, fn y -> not collides?(x, y, w, h, others) end)
    {i, id, Map.put(p, "y", y)}
  end
end
