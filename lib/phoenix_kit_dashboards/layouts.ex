defmodule PhoenixKitDashboards.Layouts do
  @moduledoc """
  Pure helpers for a grid dashboard's **layout list** — the ordered
  `config["layouts"]` entries: each a screen size with its own arrangement.

      %{"id", "name", "cols", "rows", "min_width", "width"}

  `cols` divide the board's width (rows are a real 25px, see
  `PhoenixKitDashboards.Lattice`; `rows` is kept but no longer a bound).
  `min_width` is the board width in px from which a viewer gets this layout
  automatically (the widest one that fits wins); `nil` means "only when
  chosen" (its tab, or a `?layout=` link — a wall TV). `width` is the preview
  width the builder shows it at (`nil`: the full pane).

  Every grid dashboard starts with **Computer** (64 columns, from 900px),
  **iPad** (32, from 640px) and **Phone** (16, below that); "+" adds custom
  sizes (Max and the boss, 2026-12-12).

  The numbers are the BOARD's width, not the screen's: on the admin pages the
  sidebar and padding take about 320px, so Tailwind's screen breakpoints
  (640 / 1024) would give a 1280px laptop (a 961px board) the iPad layout.
  Measured on pk1 (2026-12-21): phones get boards of 328–383px, iPads in
  portrait 697–787px and in landscape 861px, a 1280 laptop 961px, a 1366
  laptop and up 1047px and more — hence 640 and 900. `width` is the board a
  real device shows (an iPad 820 → 775px, an iPhone 390 → 345px), and `rows`
  roughly what a screen shows under the browser's bars and the admin header
  (MacBook Air 30, iPad 41, iPhone 25). A list stored before sizes existed
  (no `"sizes"` flag in config) reads as its first layout becoming Computer,
  the others staying as chosen-only sizes, and iPad and Phone added — nothing
  is rewritten until the next layout edit stores the new shape.

  Read/derivation only: reading the (normalized, clamped) list, finding an entry
  by id, the first/landing id, and minting the next unused id/name for a new
  layout. This module never touches the Repo — the layout **write** paths
  (`add_layout` / `rename_layout` / `delete_layout` / `set_grid_dims`) stay in
  `PhoenixKitDashboards.Dashboards` alongside the CAS `persist`, which still
  re-exposes `layouts/1`, `get_layout/2`, and `first_layout_id/1` as its public
  API (via `defdelegate`).
  """

  alias PhoenixKitDashboards.Lattice
  alias PhoenixKitDashboards.Schemas.Dashboard

  # The default sizes. The literal ids matter: the entries are synthesized
  # in memory until the first layout mutation persists the list, and "l1"
  # is the id every board before sizes used, so its placements carry over.
  @default_layout %{
    "id" => "l1",
    "name" => "Computer",
    "cols" => 64,
    "rows" => 30,
    "min_width" => 900,
    "width" => nil
  }
  @tablet %{
    "id" => "tablet",
    "name" => "iPad",
    "cols" => 32,
    "rows" => 41,
    "min_width" => 640,
    "width" => 775
  }
  @phone %{
    "id" => "phone",
    "name" => "Phone",
    "cols" => 16,
    "rows" => 25,
    "min_width" => 0,
    "width" => 345
  }

  @doc "The first default size (Computer), the one older boards' layout becomes."
  @spec default_layout() :: map()
  def default_layout, do: @default_layout

  @doc "The three sizes a new grid dashboard starts with."
  @spec default_sizes() :: [map()]
  def default_sizes, do: [@default_layout, @tablet, @phone]

  @doc """
  The dashboard's grid layouts, ordered. A dashboard that has never persisted
  a layout list gets the three default sizes.
  """
  @spec layouts(Dashboard.t()) :: [map()]
  def layouts(%Dashboard{} = dashboard) do
    config = dashboard.config || %{}

    case config do
      %{"layouts" => [_ | _] = entries} ->
        case Enum.filter(entries, &match?(%{"id" => _}, &1)) do
          [] -> default_sizes()
          valid when is_map_key(config, "sizes") -> Enum.map(valid, &normalize_entry/1)
          valid -> valid |> Enum.map(&normalize_entry/1) |> adopt_sizes()
        end

      _ ->
        default_sizes()
    end
  end

  @doc """
  The config with `entries` as its layout list, marked as the sized shape —
  every write of the list goes through here.
  """
  @spec put_layouts(map() | nil, [map()]) :: map()
  def put_layouts(config, entries) do
    (config || %{}) |> Map.put("layouts", entries) |> Map.put("sizes", 1)
  end

  # A list from before sizes: the first layout is the computer one (renamed
  # only if it still has a generated "Layout N" name), the rest are kept as
  # sizes shown only when chosen, and iPad and Phone join it.
  defp adopt_sizes([first | rest]) do
    name = if first["name"] =~ ~r/^Layout \d+$/, do: "Computer", else: first["name"]
    first = Map.merge(first, %{"name" => name, "min_width" => 900, "width" => nil})
    rest = Enum.map(rest, &Map.merge(&1, %{"min_width" => nil, "width" => nil}))
    kept = [first | rest]

    Enum.reduce([@tablet, @phone], kept, fn d, acc ->
      if Enum.any?(acc, &(&1["id"] == d["id"])),
        do: acc ++ [Map.put(d, "id", new_layout_id(acc))],
        else: acc ++ [d]
    end)
  end

  defp normalize_entry(%{"id" => id} = entry) do
    %{
      "id" => to_string(id),
      "name" => to_string(entry["name"] || "Layout"),
      "cols" =>
        Lattice.clamp(
          entry["cols"] || @default_layout["cols"],
          Lattice.min_dim(),
          Lattice.max_dim()
        ),
      "rows" =>
        Lattice.clamp(
          entry["rows"] || @default_layout["rows"],
          Lattice.min_dim(),
          Lattice.max_dim()
        ),
      "min_width" => px(entry["min_width"]),
      "width" => px(entry["width"])
    }
  end

  # A screen width in px (0..10000), or nil.
  defp px(v) when is_integer(v) and v >= 0, do: min(v, 10_000)
  defp px(_), do: nil

  @doc """
  The layouts a viewer gets automatically, narrowest first: every entry with
  a `min_width`, ordered by it (list order breaks ties). The first is also
  what a board narrower than every `min_width` shows. Empty when every size
  is chosen-only — then the first layout is shown.
  """
  @spec auto_layouts(Dashboard.t()) :: [map()]
  def auto_layouts(%Dashboard{} = dashboard) do
    dashboard
    |> layouts()
    |> Enum.with_index()
    |> Enum.filter(fn {e, _i} -> is_integer(e["min_width"]) end)
    |> Enum.sort_by(fn {e, i} -> {e["min_width"], i} end)
    |> Enum.map(fn {e, _i} -> e end)
  end

  @doc """
  The layout a layout's missing placements are derived from: the first in
  the list, or for the first itself the second (nil when it is alone).
  """
  @spec source_id(Dashboard.t(), String.t()) :: String.t() | nil
  def source_id(%Dashboard{} = dashboard, layout_id) do
    dashboard
    |> layouts()
    |> Enum.map(& &1["id"])
    |> Enum.find(&(&1 != layout_id))
  end

  @doc "One layout entry by id, or nil."
  @spec get_layout(Dashboard.t(), String.t()) :: map() | nil
  def get_layout(%Dashboard{} = dashboard, id) when is_binary(id) do
    Enum.find(layouts(dashboard), &(&1["id"] == id))
  end

  @doc "The id of the first (default/landing) layout."
  @spec first_layout_id(Dashboard.t()) :: String.t()
  def first_layout_id(%Dashboard{} = dashboard), do: hd(layouts(dashboard))["id"]

  @doc """
  The layout a viewer sees, given the one they had selected: `"auto"` (the
  default — the size that fits their screen, chosen by the browser) or a
  layout they picked.

  Keeps `preferred` when it still exists on this dashboard, otherwise falls
  back to `"auto"`. A viewer's choice must survive a live update — the board
  re-renders on every broadcast — but it must not survive the layout being
  deleted or the slot switching to a different dashboard.
  """
  @spec keep_layout_id(Dashboard.t() | nil, String.t() | nil) :: String.t() | nil
  def keep_layout_id(%Dashboard{} = dashboard, preferred) when is_binary(preferred) do
    if get_layout(dashboard, preferred), do: preferred, else: "auto"
  end

  def keep_layout_id(%Dashboard{}, _preferred), do: "auto"
  def keep_layout_id(_dashboard, _preferred), do: nil

  @doc """
  The layout whose placement a widget RENDERS with (its view and size): the
  chosen one, or for `"auto"` the first layout (Computer). On an auto board
  the browser moves the cards between sizes but each widget is drawn once,
  so its view is the first size's; a size chosen explicitly shows its own.
  The board and the refresh loop both ask here, so they never disagree.
  """
  @spec render_layout_id(Dashboard.t(), String.t() | nil) :: String.t()
  def render_layout_id(%Dashboard{} = dashboard, "auto"), do: first_layout_id(dashboard)
  def render_layout_id(%Dashboard{} = dashboard, nil), do: first_layout_id(dashboard)
  def render_layout_id(%Dashboard{}, id), do: id

  @doc """
  Mint a layout id not already used by `entries` — a short random id ("l" + 8
  hex chars), regenerated on the (astronomically unlikely) clash.
  """
  @spec new_layout_id([map()]) :: String.t()
  def new_layout_id(entries) do
    id = "l" <> (UUIDv7.generate() |> String.replace("-", "") |> String.slice(-8..-1//1))
    if Enum.any?(entries, &(&1["id"] == id)), do: new_layout_id(entries), else: id
  end

  @doc ~S[The next free "Size N" name for `entries` (falls back to "Size ?").]
  @spec next_layout_name([map()]) :: String.t()
  def next_layout_name(entries) do
    taken = MapSet.new(entries, & &1["name"])

    Enum.find_value(1..99, "Size ?", fn n ->
      name = "Size #{n}"
      if MapSet.member?(taken, name), do: nil, else: name
    end)
  end
end
