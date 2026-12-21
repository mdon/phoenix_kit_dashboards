defmodule PhoenixKitDashboards.Dashboards do
  @moduledoc """
  Context for dashboard pages and their widget layouts.

  Persistence follows the `phoenix_kit_crm` precedent: the dashboard row holds a
  JSONB `layout` list of widget instances, read and written whole. The host app's
  repo is reached via `PhoenixKit.RepoHelper.repo/0` — this module never owns a
  repo of its own.
  """

  import Ecto.Query

  alias PhoenixKit.PubSubHelper
  alias PhoenixKit.RepoHelper
  alias PhoenixKitDashboards.Binds
  alias PhoenixKitDashboards.Grid
  alias PhoenixKitDashboards.Lattice
  alias PhoenixKitDashboards.Layout
  alias PhoenixKitDashboards.Layouts
  alias PhoenixKitDashboards.Registry
  alias PhoenixKitDashboards.Schemas.Dashboard
  alias PhoenixKitDashboards.Sizing
  alias PhoenixKitDashboards.Widget

  # Free/pixel-canvas widget bounds (px) — the values live in Lattice, the one
  # home for geometry constants.
  @free_min_px Lattice.free_min_px()
  @free_max_px Lattice.free_max_px()
  @free_max_pos Lattice.free_max_pos()

  # px per lattice unit when seeding a new widget's pixel-canvas geometry from
  # its span (the lattice cell is 25px, so the pixel seed mirrors the grid).
  @pixel_seed_col 25
  @pixel_seed_row 25

  @doc """
  Dashboards visible to a user: their own personal ones, all shared/system ones,
  and any `role`-scoped ones whose `role_uuid` is in `role_uuids` (the user's
  roles — empty by default, so `/1` keeps the personal + system behaviour).
  """
  @spec list_for_user(user_uuid :: String.t(), role_uuids :: [String.t()]) :: [Dashboard.t()]
  def list_for_user(user_uuid, role_uuids \\ [])
      when is_binary(user_uuid) and is_list(role_uuids) do
    query =
      from(d in Dashboard,
        where:
          d.owner_user_uuid == ^user_uuid or d.scope == "system" or
            (d.scope == "role" and d.role_uuid in ^role_uuids),
        order_by: [asc: d.position, asc: d.inserted_at]
      )

    repo().all(query)
  end

  @doc """
  Every SHARED (`scope == "system"`) dashboard, ordered — the pool visible to
  all users, e.g. the project-tab link picker.
  """
  @spec list_system() :: [Dashboard.t()]
  def list_system do
    repo().all(
      from(d in Dashboard,
        where: d.scope == "system",
        order_by: [asc: d.position, asc: d.inserted_at]
      )
    )
  end

  @doc "Fetch one dashboard by uuid, or nil (nil too for a malformed id)."
  @spec get(String.t()) :: Dashboard.t() | nil
  def get(uuid) when is_binary(uuid) do
    # A non-UUID id would make `Repo.get` raise `Ecto.Query.CastError` (the PK
    # is UUIDv7) — but every caller treats "not found" as nil, and hostile
    # `/dashboards/<junk>` URLs / crafted `phx-value-uuid` reach here. Validate
    # first so a bad id is a clean nil, not a 500.
    case Ecto.UUID.cast(uuid) do
      {:ok, valid} -> repo().get(Dashboard, valid)
      :error -> nil
    end
  end

  def get(_uuid), do: nil

  @doc """
  Whether a dashboard is visible to a user — the single scope-visibility rule,
  mirroring `list_for_user/2`'s WHERE clause. Both LiveViews use this so the list
  page and the builder never disagree about access.
  """
  @spec visible_to?(Dashboard.t(), user_uuid :: String.t() | nil, role_uuids :: [String.t()]) ::
          boolean()
  def visible_to?(%Dashboard{} = dashboard, user_uuid, role_uuids \\ []) do
    dashboard.scope == "system" or
      (dashboard.scope == "role" and dashboard.role_uuid in role_uuids) or
      (is_binary(user_uuid) and dashboard.owner_user_uuid == user_uuid)
  end

  @doc """
  Return the user's default personal dashboard, creating an empty one on first
  access. Host-facing helper for a "default dashboard" landing page — the
  built-in module lists dashboards rather than opening one, so nothing in this
  package calls it; it's public API for hosts that want the get-or-create-default
  pattern.
  """
  @spec get_or_create_default(user_uuid :: String.t()) :: Dashboard.t() | nil
  def get_or_create_default(user_uuid) when is_binary(user_uuid) do
    # Ordered so a duplicate default (a rare concurrent-first-access race — no
    # unique index guards is_default) resolves to the SAME row on every read.
    query =
      from(d in Dashboard,
        where: d.owner_user_uuid == ^user_uuid and d.is_default == true,
        order_by: [asc: d.inserted_at, asc: d.uuid],
        limit: 1
      )

    case repo().one(query) do
      nil ->
        case create(
               %{
                 title: "My Dashboard",
                 scope: "personal",
                 owner_user_uuid: user_uuid,
                 is_default: true
               },
               actor_uuid: user_uuid
             ) do
          {:ok, dashboard} ->
            dashboard

          # A create error here is a lost concurrent first-access race (no unique
          # index on is_default) — the winner's row now satisfies the query. A
          # genuine DB failure returns nil rather than raising a MatchError.
          {:error, _} ->
            repo().one(query)
        end

      dashboard ->
        dashboard
    end
  end

  # Most `-N` suffixes tried before giving up on a unique slug (a runaway guard;
  # a real user never has this many same-titled dashboards).
  @max_slug_attempts 50

  @doc """
  Create a dashboard. The slug (derived from the title) is auto-uniquified per
  owner — a blank or repeated title gets a `-2`, `-3`, … suffix instead of failing
  the `[owner_user_uuid, slug]` unique constraint. A free slug is picked by query
  (so nil-owner/system dashboards uniquify too, where Postgres treats NULLs as
  distinct) and a constraint clash under concurrency is retried.
  """
  @spec create(map(), keyword()) :: {:ok, Dashboard.t()} | {:error, Ecto.Changeset.t()}
  def create(attrs, opts \\ []) do
    base = attrs |> attr(:title) |> Kernel.||("") |> Dashboard.slugify()
    insert_unique(attrs, base, attr(attrs, :owner_user_uuid), 0, opts)
  end

  defp insert_unique(attrs, base, owner, attempt, opts) do
    result =
      %Dashboard{}
      |> Dashboard.changeset(put_slug(attrs, free_slug(base, owner)))
      |> repo().insert()

    case result do
      {:error, %Ecto.Changeset{errors: errors}} ->
        # Lost the slug to a concurrent insert between the query and ours — retry.
        if attempt < @max_slug_attempts and Keyword.has_key?(errors, :slug),
          do: insert_unique(attrs, base, owner, attempt + 1, opts),
          else: result

      {:ok, _dashboard} ->
        log_on_ok(result, "dashboard.created", opts)
    end
  end

  # `base`, or the first `base-2`/`base-3`/… not already taken by this owner.
  defp free_slug(base, owner) do
    taken = owner_slugs(base, owner)

    if MapSet.member?(taken, base) do
      2
      |> Stream.iterate(&(&1 + 1))
      |> Stream.map(&"#{base}-#{&1}")
      |> Enum.find(&(not MapSet.member?(taken, &1)))
    else
      base
    end
  end

  defp owner_slugs(base, owner) do
    query = from(d in Dashboard, where: ilike(d.slug, ^"#{base}%"), select: d.slug)

    query =
      if is_nil(owner),
        do: where(query, [d], is_nil(d.owner_user_uuid)),
        else: where(query, [d], d.owner_user_uuid == ^owner)

    query |> repo().all() |> MapSet.new()
  end

  # Read an attr by atom key, tolerating a string-keyed map.
  defp attr(attrs, key), do: Map.get(attrs, key) || Map.get(attrs, to_string(key))

  # Inject the slug with the SAME key style as `attrs` — Ecto's `cast/4` rejects a
  # map with mixed atom+string keys, so a string-keyed attrs map must get "slug".
  defp put_slug(attrs, slug) do
    if attrs == %{} or Enum.any?(attrs, fn {k, _} -> is_atom(k) end),
      do: Map.put(attrs, :slug, slug),
      else: Map.put(attrs, "slug", slug)
  end

  @doc """
  Clone a dashboard into a new **personal** dashboard owned by `user_uuid` —
  copies the layout (with fresh instance ids) and config. Lets a user take a
  private, editable copy of a shared/system dashboard.
  """
  @spec clone(Dashboard.t(), user_uuid :: String.t(), keyword()) ::
          {:ok, Dashboard.t()} | {:error, Ecto.Changeset.t()}
  def clone(%Dashboard{} = source, user_uuid, opts \\ []) when is_binary(user_uuid) do
    layout = Enum.map(source.layout, fn inst -> Map.put(inst, "id", UUIDv7.generate()) end)

    create(
      %{
        title: "#{source.title} (copy)",
        scope: "personal",
        owner_user_uuid: user_uuid,
        layout: layout,
        # A copy is not placed anywhere until someone says so. `config` now
        # carries the personal placement (`"slot"`), and carrying it into the
        # clone would give one person two dashboards claiming the same place,
        # with the winner decided by row order.
        config: Map.delete(source.config || %{}, "slot")
      },
      # A clone logs as dashboard.created like any create, but stays
      # distinguishable in the audit trail via the source pointer.
      Keyword.put(opts, :log_extra, %{"cloned_from" => source.uuid})
    )
  end

  @doc "Update a dashboard's metadata."
  @spec update(Dashboard.t(), map(), keyword()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def update(%Dashboard{} = dashboard, attrs, opts \\ []) do
    dashboard
    |> Dashboard.changeset(attrs)
    |> persist()
    |> log_on_ok("dashboard.updated", opts)
  end

  @doc "Delete a dashboard."
  @spec delete(Dashboard.t(), keyword()) :: {:ok, Dashboard.t()} | {:error, Ecto.Changeset.t()}
  def delete(%Dashboard{} = dashboard, opts \\ []) do
    result =
      dashboard
      |> repo().delete()
      |> log_on_ok("dashboard.deleted", opts)

    with {:ok, deleted} <- result do
      broadcast(topic(deleted.uuid), {:dashboard_deleted, deleted.uuid})
    end

    result
  end

  @doc "Persist a new full layout (the hot path while editing the grid)."
  @spec save_layout(Dashboard.t(), [map()]) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def save_layout(%Dashboard{} = dashboard, layout) when is_list(layout) do
    dashboard
    |> Dashboard.layout_changeset(layout)
    |> persist()
  end

  @doc """
  Add a widget instance for `widget_key` to a dashboard's layout, seeded with the
  widget type's default size and settings — the grid placement takes the first
  FREE cell on the home layout, the pixel geometry stacks below the existing
  widgets. Returns the updated dashboard.
  """
  @spec add_widget(Dashboard.t(), widget_key :: String.t(), keyword()) ::
          {:ok, Dashboard.t()} | {:error, term()}
  def add_widget(%Dashboard{} = dashboard, widget_key, opts \\ []) do
    # Unlike add_widget_at/6, this does NOT materialize_grid first: it appends at
    # the first free cell (new_instance) without pinning the other widgets'
    # derived placements. Explicit-cell placement (add_widget_at) needs a stable
    # grid to anchor against, so it materializes; a plain append doesn't disturb
    # anyone, so it skips that write.
    case Registry.get(widget_key) do
      nil ->
        {:error, :unknown_widget}

      %Widget{} = widget ->
        layout_id = Keyword.get(opts, :layout_id) || first_layout_id(dashboard)

        dashboard
        |> save_layout(dashboard.layout ++ [new_instance(dashboard, widget, layout_id)])
        |> log_on_ok("dashboard.widget_added", opts, %{"widget_key" => widget.key})
    end
  end

  @doc """
  Add a widget at an explicit grid cell on `layout_id` (a catalog drag-out drop) —
  `x`/`y` 0-based, clamped into the columns. The new widget keeps that cell
  and the layout settles around it (`Grid.settle/3`: whatever it lands on moves
  down; nothing else moves). Logs `dashboard.widget_added`.
  """
  @spec add_widget_at(
          Dashboard.t(),
          widget_key :: String.t(),
          String.t(),
          integer(),
          integer(),
          keyword()
        ) ::
          {:ok, Dashboard.t()}
          | {:error, :stale | :unknown_widget | Ecto.Changeset.t()}
  def add_widget_at(%Dashboard{} = dashboard, widget_key, layout_id, x, y, opts \\ [])
      when is_binary(layout_id) and is_integer(x) and is_integer(y) do
    case Registry.get(widget_key) do
      nil ->
        {:error, :unknown_widget}

      %Widget{} = widget ->
        # Pin the layout first so placing the new widget can't shift others
        # that were still packed-at-render.
        dashboard = materialize_grid(dashboard, layout_id)
        cols = grid_cols(dashboard, layout_id)
        w = min(widget.default_size.w, cols)
        h = min(widget.default_size.h, Grid.max_rows())
        x = clamp(x, 0, max(cols - w, 0))
        y = clamp(y, 0, max(Grid.max_rows() - h, 0))

        instance =
          dashboard
          |> new_instance(widget, layout_id)
          |> Layout.put_placement(layout_id, %{
            "x" => x,
            "y" => y,
            "w" => w,
            "h" => h,
            "hidden" => false,
            "pos" => length(dashboard.layout)
          })

        dashboard
        |> settle_and_save(layout_id, instance["id"], %{}, [instance])
        |> log_on_ok("dashboard.widget_added", opts, %{"widget_key" => widget.key})
    end
  end

  @doc """
  Add a widget at an explicit pixel position on the free canvas (a catalog
  drag-out drop) — `fx`/`fy` clamped to the top-left; size is the widget type's
  default seed. Logs `dashboard.widget_added`.
  """
  @spec add_widget_px(Dashboard.t(), widget_key :: String.t(), integer(), integer(), keyword()) ::
          {:ok, Dashboard.t()} | {:error, :unknown_widget | Ecto.Changeset.t()}
  def add_widget_px(%Dashboard{} = dashboard, widget_key, fx, fy, opts \\ [])
      when is_integer(fx) and is_integer(fy) do
    case Registry.get(widget_key) do
      nil ->
        {:error, :unknown_widget}

      %Widget{} = widget ->
        # Same one-screen-past-existing-content bound as place_widget_px — the
        # new instance isn't in dashboard.layout yet, so every existing widget
        # counts.
        max_x = pixel_bound(dashboard, :x)
        max_y = pixel_bound(dashboard, :y)

        instance =
          dashboard
          |> new_instance(widget, first_layout_id(dashboard))
          |> Layout.put_pixel(%{
            "fx" => clamp(fx, 0, max_x),
            "fy" => clamp(fy, 0, max_y)
          })

        dashboard
        |> save_layout(dashboard.layout ++ [instance])
        |> log_on_ok("dashboard.widget_added", opts, %{"widget_key" => widget.key})
    end
  end

  # A fresh widget instance with the default geometry: `pixel` stacked below
  # the existing widgets, and the grid placement seeded at `layout_id`'s first
  # FREE cell. Other layouts pack it first-fit at render (pinned on edit).
  defp new_instance(dashboard, %Widget{} = widget, layout_id) do
    home = layout_id
    cols = grid_cols(dashboard, home)
    w = widget.default_size.w
    h = widget.default_size.h
    seed_w = min(w, cols)
    seed_h = min(h, Grid.max_rows())

    occupied = dashboard |> resolve_items(home) |> Enum.map(fn {_i, p} -> p end)

    {x, y} = Grid.slot(occupied, seed_w, seed_h, cols, Grid.max_rows())

    %{
      "id" => UUIDv7.generate(),
      "widget_key" => widget.key,
      "view" => Widget.default_view(widget),
      "settings" => Widget.default_settings(widget),
      "pixel" => %{
        "fx" => 0,
        "fy" => next_pixel_y(dashboard.layout),
        "fw" => w * @pixel_seed_col,
        "fh" => h * @pixel_seed_row
      },
      "bp" => %{
        home => %{
          "x" => x,
          "y" => y,
          "w" => seed_w,
          "h" => seed_h,
          "hidden" => false,
          "pos" => length(dashboard.layout)
        }
      }
    }
  end

  @doc """
  Re-pack a **layout's** grid to `ordered_ids`: every widget gets the first
  free cell in that order (reflow + compact), so the ids' order becomes the
  reading order. Unknown ids are filtered/deduped; unnamed widgets keep their
  relative order after the named ones. A layout
  tweak — not activity-logged.
  """
  @spec reorder_widgets(Dashboard.t(), String.t(), [String.t()]) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def reorder_widgets(%Dashboard{} = dashboard, layout_id, ordered_ids)
      when is_binary(layout_id) and is_list(ordered_ids) do
    dashboard = materialize_grid(dashboard, layout_id)
    cols = grid_cols(dashboard, layout_id)
    rows = Grid.max_rows()

    order =
      ordered_ids |> Enum.filter(&is_binary/1) |> Enum.uniq() |> Enum.with_index() |> Map.new()

    ranked =
      dashboard.layout
      |> Enum.with_index()
      |> Enum.sort_by(fn {item, idx} ->
        {Map.get(order, item["id"], map_size(order) + idx), idx}
      end)

    # Packed in the chosen order, then settled — so what is stored is what
    # renders (codex, 2026-12-01: a compact fallback could leave a widget
    # that the next render floated up).
    packed =
      ranked
      |> Enum.map(fn {item, _idx} -> Layout.placement(item, layout_id) end)
      |> Grid.compact(cols, rows)
      |> Enum.with_index()
      |> Enum.map(fn {p, i} -> {Integer.to_string(i), p} end)
      |> Grid.settle(cols)
      |> Enum.map(fn {_i, p} -> p end)

    placements =
      ranked
      |> Enum.zip(packed)
      |> Enum.with_index()
      |> Map.new(fn {{{item, _idx}, placement}, pos} ->
        {item["id"], Map.put(placement, "pos", pos)}
      end)

    layout =
      Enum.map(dashboard.layout, fn item ->
        Layout.put_placement(item, layout_id, Map.fetch!(placements, item["id"]))
      end)

    save_pinned(dashboard, layout)
  end

  @doc """
  Place a grid widget at an explicit cell — `x` (column) / `y` (row), 0-based —
  on layout `layout_id`; `x` is clamped so the span stays within the columns.
  The widget keeps that cell and the rest of the layout settles around it
  (`Grid.settle/3`): what it lands on moves down and nothing else moves (free
  placement) — the drag hook's preview runs the same
  steps, so the drop lands exactly where it was shown. A layout tweak — not
  activity-logged.
  """
  @spec place_widget_grid(
          Dashboard.t(),
          instance_id :: String.t(),
          String.t(),
          integer(),
          integer()
        ) :: {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def place_widget_grid(%Dashboard{} = dashboard, instance_id, layout_id, x, y)
      when is_binary(layout_id) and is_integer(x) and is_integer(y) do
    dashboard = materialize_grid(dashboard, layout_id)

    case Enum.find(dashboard.layout, &(&1["id"] == instance_id)) do
      nil -> {:ok, dashboard}
      item -> place_at_cell(dashboard, item, instance_id, layout_id, x, y)
    end
  end

  defp place_at_cell(dashboard, item, instance_id, layout_id, x, y) do
    cols = grid_cols(dashboard, layout_id)
    placement = Layout.placement(item, layout_id)
    w = min(max(int(placement["w"], 1), 1), cols)
    h = max(int(placement["h"], 1), 1)
    x = clamp(x, 0, max(cols - w, 0))
    y = clamp(y, 0, max(Grid.max_rows() - h, 0))

    # The coerced h is written too — healing a legacy/tampered string span,
    # not just reading past it on every render.
    settle_and_save(dashboard, layout_id, instance_id, %{
      "x" => x,
      "y" => y,
      "w" => w,
      "h" => h
    })
  end

  # Settle a layout's grid around `pinned` (`Grid.settle/3`) and persist every
  # widget's resulting cell. It starts from the board AS RENDERED
  # (`resolve_items/2`, which is already settled) — the cells the drag, resize
  # and catalog previews read from the page — with the pinned widget's new
  # `pin` cell/span laid over its own; starting from the stored cells instead
  # could save a different order than the preview showed (codex, 2026-12-01).
  # `added` are new instances (already carrying their placement), appended.
  defp settle_and_save(dashboard, layout_id, pinned, pin, added \\ []) do
    cols = grid_cols(dashboard, layout_id)

    rendered =
      dashboard |> resolve_items(layout_id) |> Map.new(fn {item, p} -> {item["id"], p} end)

    layout = dashboard.layout ++ added

    settled =
      layout
      |> Enum.map(fn inst ->
        base = Map.get(rendered, inst["id"]) || Layout.placement(inst, layout_id)
        {inst["id"], if(inst["id"] == pinned, do: Map.merge(base, pin), else: base)}
      end)
      |> Grid.settle(cols, pinned)

    layout =
      layout
      |> Enum.zip(settled)
      |> Enum.map(fn {inst, {_id, p}} ->
        Layout.put_placement(inst, layout_id, Map.take(p, ~w(x y w h)))
      end)

    save_pinned(dashboard, layout)
  end

  @doc """
  Set a grid widget's `w`/`h` span on layout `layout_id`, clamped to the
  widget type's min/max and to the columns from the widget's own `x`. The
  widget keeps its cell and the layout settles around the new size
  (`Grid.settle/3`): neighbours it now covers move down; a shrink leaves
  what was below where it is. A layout tweak — not activity-logged.
  """
  @spec resize_widget(
          Dashboard.t(),
          instance_id :: String.t(),
          String.t(),
          pos_integer(),
          pos_integer()
        ) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def resize_widget(%Dashboard{} = dashboard, instance_id, layout_id, w, h)
      when is_binary(layout_id) do
    dashboard = materialize_grid(dashboard, layout_id)
    cols = grid_cols(dashboard, layout_id)

    case Enum.find(dashboard.layout, &(&1["id"] == instance_id)) do
      nil ->
        {:ok, dashboard}

      inst ->
        x = (resolve_placement(dashboard, instance_id, layout_id) || %{})["x"] |> int(0)

        settle_and_save(
          dashboard,
          layout_id,
          instance_id,
          resized_span(inst, layout_id, w, h, x, cols)
        )
    end
  end

  # The type's minimum gives way to the room left at the widget's column (a
  # widget parked against the right edge), never the other way round.
  defp resized_span(inst, layout_id, w, h, x, cols) do
    {min, max} = Sizing.bounds(inst, layout_id)
    room = max(cols - x, 1)

    %{
      "w" => w |> int(min.w) |> clamp(min(min.w, room), min(max.w, room)),
      "h" => h |> int(min.h) |> clamp(min.h, min(max.h, Grid.max_rows()))
    }
  end

  @doc """
  Show/hide a grid widget on `layout_id` (so a layout can drop non-essentials). A layout
  tweak — not activity-logged.

  Host-facing: the render path fully supports hidden widgets (they keep their
  cells and the builder dims them; `resolve_items/3` `visible: true` filters
  them for the runtime), but the built-in builder ships no hide toggle yet — a
  host wires this setter (with `resolve_hidden?/3`) to its own UI.
  """
  @spec hide_widget(Dashboard.t(), instance_id :: String.t(), String.t(), boolean()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def hide_widget(%Dashboard{} = dashboard, instance_id, layout_id, hidden)
      when is_binary(layout_id) and is_boolean(hidden) do
    dashboard = materialize_grid(dashboard, layout_id)

    layout =
      Enum.map(dashboard.layout, fn
        %{"id" => ^instance_id} = inst ->
          Layout.put_placement(inst, layout_id, %{"hidden" => hidden})

        inst ->
          inst
      end)

    save_pinned(dashboard, layout)
  end

  # ── Grid layouts (user-defined named grids) ────────────────────────
  #
  # A grid dashboard is composed of an ordered list of LAYOUTS stored in
  # config["layouts"] = [%{"id","name","cols","rows"}] — each a column count
  # dividing the board's width, rows a real 25px (see
  # `PhoenixKitDashboards.Lattice`; the stored rows no longer bound anything).
  # Widgets are dashboard-level; each widget's geometry is embedded per layout
  # id (item["bp"][layout_id]). A layout without a stored placement for a
  # widget packs it first-fit at render (pinned on first edit).

  # The pure layout-list helpers (reading/normalizing the list, finding an
  # entry, minting the next id/name, the default entry) live in
  # `PhoenixKitDashboards.Layouts`; these delegates keep the long-standing
  # `Dashboards.layouts/1` etc. as the module's public read API.
  @doc """
  The dashboard's grid layouts, ordered. A dashboard that has never persisted
  a layout list gets the default single "Layout 1" (64×36).
  """
  @spec layouts(Dashboard.t()) :: [map()]
  defdelegate layouts(dashboard), to: Layouts

  @doc "One layout entry by id, or nil."
  @spec get_layout(Dashboard.t(), String.t()) :: map() | nil
  defdelegate get_layout(dashboard, id), to: Layouts

  @doc "The id of the first (default/landing) layout."
  @spec first_layout_id(Dashboard.t()) :: String.t()
  defdelegate first_layout_id(dashboard), to: Layouts

  @doc """
  Add a custom size: named "Size N" by default, shown only when chosen (no
  `min_width` until the owner sets one), its columns and every widget's cell
  copied from the `source_id` layout (the active one) — so "+" doubles as
  duplicate-of-active. Returns `{:ok, dashboard, new_entry}`.
  """
  @spec add_layout(Dashboard.t(), String.t(), keyword()) ::
          {:ok, Dashboard.t(), map()} | {:error, :stale | Ecto.Changeset.t()}
  def add_layout(%Dashboard{} = dashboard, source_id, opts \\ []) when is_binary(source_id) do
    entries = layouts(dashboard)
    source = Enum.find(entries, hd(entries), &(&1["id"] == source_id))

    entry = %{
      "id" => Layouts.new_layout_id(entries),
      "name" => Keyword.get(opts, :name) || Layouts.next_layout_name(entries),
      "cols" => source["cols"],
      "rows" => source["rows"],
      "min_width" => nil,
      "width" => source["width"]
    }

    # The same columns, so every widget keeps exactly the cell it has on the
    # source (free placement: its gaps too).
    seeds =
      dashboard
      |> resolve_items(source["id"])
      |> Map.new(fn {item, p} -> {item["id"], Map.take(p, ~w(x y w h hidden))} end)

    layout =
      Enum.map(dashboard.layout, fn item ->
        case seeds[item["id"]] do
          nil -> item
          p -> Layout.put_placement(item, entry["id"], p)
        end
      end)

    config = Layouts.put_layouts(dashboard.config, entries ++ [entry])

    dashboard
    |> Ecto.Changeset.change(config: config)
    |> Ecto.Changeset.force_change(:layout, layout)
    |> persist()
    |> case do
      {:ok, updated} -> {:ok, updated, entry}
      error -> error
    end
  end

  @doc "Rename a layout (blank names are ignored). Not activity-logged."
  @spec rename_layout(Dashboard.t(), String.t(), String.t()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def rename_layout(%Dashboard{} = dashboard, id, name)
      when is_binary(id) and is_binary(name) do
    name = String.trim(name)

    if name == "" do
      {:ok, dashboard}
    else
      entries =
        Enum.map(layouts(dashboard), fn
          %{"id" => ^id} = entry -> Map.put(entry, "name", String.slice(name, 0, 60))
          entry -> entry
        end)

      dashboard
      |> Dashboard.config_changeset(Layouts.put_layouts(dashboard.config, entries))
      |> persist()
    end
  end

  @doc """
  Delete a layout and every widget placement stored under its id (widgets are
  dashboard-level — they live on in the other layouts, packing first-fit where
  they had no explicit placement). The last layout can't be deleted
  (`{:error, :last_layout}`).
  """
  @spec delete_layout(Dashboard.t(), String.t()) ::
          {:ok, Dashboard.t()} | {:error, :last_layout | Ecto.Changeset.t()}
  def delete_layout(%Dashboard{} = dashboard, id) when is_binary(id) do
    entries = layouts(dashboard)

    cond do
      not Enum.any?(entries, &(&1["id"] == id)) ->
        {:ok, dashboard}

      length(entries) <= 1 ->
        {:error, :last_layout}

      true ->
        config =
          Layouts.put_layouts(dashboard.config, Enum.reject(entries, &(&1["id"] == id)))

        layout = Enum.map(dashboard.layout, &drop_layout_entry(&1, id))

        dashboard
        |> Ecto.Changeset.change(config: config)
        |> Ecto.Changeset.force_change(:layout, layout)
        |> persist()
    end
  end

  defp drop_layout_entry(%{"bp" => map} = inst, id) when is_map(map),
    do: Map.put(inst, "bp", Map.delete(map, id))

  defp drop_layout_entry(inst, _id), do: inst

  @doc """
  Set when a size is used: `min_width` — the board width in px from which a
  viewer gets it automatically (`nil`: only when chosen) — and `width`, the
  width the builder previews it at (`nil`: the full pane). Values are clamped
  to 0..10000. Not activity-logged.
  """
  @spec set_layout_screen(Dashboard.t(), String.t(), integer() | nil, integer() | nil) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def set_layout_screen(%Dashboard{} = dashboard, id, min_width, width) when is_binary(id) do
    screen = %{"min_width" => screen_px(min_width), "width" => screen_px(width)}

    entries =
      Enum.map(layouts(dashboard), fn
        %{"id" => ^id} = entry -> Map.merge(entry, screen)
        entry -> entry
      end)

    dashboard
    |> Dashboard.config_changeset(Layouts.put_layouts(dashboard.config, entries))
    |> persist()
  end

  defp screen_px(v) when is_integer(v), do: clamp(v, 0, 10_000)
  defp screen_px(_), do: nil

  @doc """
  **Tidy up** a layout: every widget floats as high as it can (`Grid.pack_up/2`),
  closing the gaps free placement leaves. Not activity-logged.
  """
  @spec tidy_layout(Dashboard.t(), String.t()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def tidy_layout(%Dashboard{} = dashboard, layout_id) when is_binary(layout_id) do
    dashboard = materialize_grid(dashboard, layout_id)
    cols = grid_cols(dashboard, layout_id)

    packed =
      dashboard
      |> resolve_items(layout_id)
      |> Enum.map(fn {item, p} -> {item["id"], p} end)
      |> Grid.pack_up(cols)
      |> Map.new()

    layout =
      Enum.map(dashboard.layout, fn item ->
        case packed[item["id"]] do
          nil -> item
          p -> Layout.put_placement(item, layout_id, Map.take(p, ~w(x y w h)))
        end
      end)

    save_pinned(dashboard, layout)
  end

  @doc """
  Forget a layout's own arrangement so it follows its source again
  (`Layouts.source_id/2`, normally Computer): every widget is placed afresh
  from there, widths scaled to this layout's columns. The builder's "Reset
  from …". Not activity-logged.
  """
  @spec reset_layout(Dashboard.t(), String.t()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def reset_layout(%Dashboard{} = dashboard, layout_id) when is_binary(layout_id) do
    save_pinned(dashboard, Enum.map(dashboard.layout, &drop_layout_entry(&1, layout_id)))
  end

  # NOTE: grid_cols/grid_rows read through get_layout → layouts/1, which already
  # clamps cols/rows to the lattice bounds [min_dim, max_dim] (a tampered/huge or
  # non-integer stored dim can't reach design_width/height uncapped). Only the
  # PIXEL read path (BuilderLive.free_geometry, via Layout.pixel) needed a new
  # read-side clamp — Layout.pixel doesn't bound fw/fh.
  @doc "The column count of a layout (default entry's when the id is unknown)."
  @spec grid_cols(Dashboard.t(), String.t()) :: pos_integer()
  def grid_cols(%Dashboard{} = dashboard, layout_id) do
    case get_layout(dashboard, layout_id) do
      %{"cols" => cols} -> cols
      nil -> Layouts.default_layout()["cols"]
    end
  end

  @doc "The row count of a layout (default entry's when the id is unknown)."
  @spec grid_rows(Dashboard.t(), String.t()) :: pos_integer()
  def grid_rows(%Dashboard{} = dashboard, layout_id) do
    case get_layout(dashboard, layout_id) do
      %{"rows" => rows} -> rows
      nil -> Layouts.default_layout()["rows"]
    end
  end

  @doc """
  Set a layout's lattice dimensions (the builder's inputs, steppers, and the
  "Fit this screen" button). Each axis clamps into
  `#{Lattice.min_dim()}..#{Lattice.max_dim()}` and never below the extent
  widgets already occupy (shrinking never cuts into a placed widget — the
  target is raised to fit instead). A layout tweak — not activity-logged.
  """
  @spec set_grid_dims(Dashboard.t(), String.t(), integer(), integer()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def set_grid_dims(%Dashboard{} = dashboard, layout_id, cols, rows)
      when is_binary(layout_id) and is_integer(cols) and is_integer(rows) do
    case get_layout(dashboard, layout_id) do
      nil ->
        {:ok, dashboard}

      _entry ->
        # Pin resolved placements first so a dimension change can't reshuffle
        # not-yet-pinned (packed-at-render) widgets.
        dashboard = materialize_grid(dashboard, layout_id)

        cols =
          cols
          |> clamp(Lattice.min_dim(), Lattice.max_dim())
          |> max(occupied_extent(dashboard, layout_id, :cols))

        rows =
          rows
          |> clamp(Lattice.min_dim(), Lattice.max_dim())
          |> max(occupied_extent(dashboard, layout_id, :rows))

        entries =
          Enum.map(layouts(dashboard), fn
            %{"id" => ^layout_id} = entry ->
              entry |> Map.put("cols", cols) |> Map.put("rows", rows)

            entry ->
              entry
          end)

        config = Layouts.put_layouts(dashboard.config, entries)

        dashboard
        |> Ecto.Changeset.change(config: config)
        |> Ecto.Changeset.force_change(:layout, dashboard.layout)
        |> persist()
    end
  end

  @doc "The design-space canvas width for a layout (gapless lattice)."
  @spec design_width(Dashboard.t(), String.t()) :: pos_integer()
  def design_width(%Dashboard{} = dashboard, layout_id) do
    Lattice.design_width(grid_cols(dashboard, layout_id))
  end

  @doc "The design-space canvas height for a layout (gapless lattice)."
  @spec design_height(Dashboard.t(), String.t()) :: pos_integer()
  def design_height(%Dashboard{} = dashboard, layout_id) do
    Lattice.design_height(grid_rows(dashboard, layout_id))
  end

  # The furthest cell (exclusive) widgets occupy on an axis — the shrink floor.
  # (Hidden widgets keep their cells, so they count too.)
  defp occupied_extent(dashboard, layout_id, dim) do
    dashboard
    |> resolve_items(layout_id)
    |> Enum.map(fn {_item, p} ->
      case dim do
        :cols -> if is_integer(p["x"]), do: p["x"] + max(Lattice.to_int(p["w"], 1), 1), else: 0
        :rows -> if is_integer(p["y"]), do: p["y"] + max(Lattice.to_int(p["h"], 1), 1), else: 0
      end
    end)
    |> Enum.max(fn -> 0 end)
  end

  @doc """
  The `{item, placement}` pairs to render for a layout — the single render
  path. Every returned placement carries explicit cells (`x`/`y`) plus
  `w`/`h`/`hidden`: stored cells render verbatim; placements without stored
  cells for this layout (a widget added elsewhere, or pre-cells legacy data)
  pack first-fit into the remaining free cells in `pos` order — pinned on
  their first edit, no migration.

  Ordered by reading order (`y`, then `x`); **hidden widgets are included**
  (the builder dims them and they keep their cells; pass `visible: true` — or
  filter `placement["hidden"]` — for the runtime).
  """
  @spec resolve_items(Dashboard.t(), String.t(), keyword()) :: [{map(), map()}]
  def resolve_items(%Dashboard{} = dashboard, layout_id, opts \\ []) do
    items = resolve_designed(dashboard, layout_id)

    if opts[:visible], do: Enum.reject(items, fn {_i, p} -> p["hidden"] == true end), else: items
  end

  @doc """
  The **resolved** grid placement for one widget on `layout_id` — exactly what
  `resolve_items/3` renders for it, or `nil` if the widget isn't in the layout.
  Use this (not `Layout.placement/2`) anywhere that must match what's on screen —
  e.g. the Settings modal's inputs, so a save doesn't overwrite a derived
  placement with the default.
  """
  @spec resolve_placement(Dashboard.t(), instance_id :: String.t(), String.t()) :: map() | nil
  def resolve_placement(%Dashboard{} = dashboard, id, layout_id) do
    case Enum.find(resolve_items(dashboard, layout_id), fn {item, _p} -> item["id"] == id end) do
      nil -> nil
      {_item, placement} -> placement
    end
  end

  @doc """
  Whether a widget is currently hidden on `layout_id` (stored or derived). The read
  counterpart to `hide_widget/4` — host-facing (see that function's note).
  """
  @spec resolve_hidden?(Dashboard.t(), instance_id :: String.t(), String.t()) :: boolean()
  def resolve_hidden?(%Dashboard{} = dashboard, id, layout_id) do
    case resolve_placement(dashboard, id, layout_id) do
      nil -> false
      placement -> placement["hidden"] == true
    end
  end

  @doc """
  Free/pixel-canvas mode: place a widget at absolute pixels (`fx`, `fy`). Each
  is clamped to `[0, one screen past the furthest OTHER widget]` (capped at the
  absolute `@free_max_pos`): the canvas can grow by a screenful per move, but a
  single crafted `move_widget_to` can't balloon it to 20000px for every viewer
  of a shared dashboard (`free_canvas_dims` sizes the canvas to contain widgets).
  Pixel geometry is embedded so it never disturbs the grid placement. A layout
  tweak — not activity-logged.
  """
  @spec place_widget_px(Dashboard.t(), instance_id :: String.t(), integer(), integer()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def place_widget_px(%Dashboard{} = dashboard, instance_id, fx, fy) do
    max_x = pixel_bound(dashboard, :x)
    max_y = pixel_bound(dashboard, :y)

    update_item(dashboard, instance_id, fn inst ->
      Layout.put_pixel(inst, %{
        "fx" => clamp(fx, 0, max_x),
        "fy" => clamp(fy, 0, max_y)
      })
    end)
  end

  # The furthest a widget may be positioned on an axis: one screen (@free_max_px)
  # past the furthest EXISTING widget edge, capped at @free_max_pos. Includes the
  # widget being moved (its own current edge counts) so a widget already parked
  # far out isn't yanked back when peers move nearer — a micro-drag or a settings
  # re-save that resubmits its current fx/fy keeps it in place. Lets the canvas
  # grow a screenful per move while blocking a single-event balloon.
  defp pixel_bound(dashboard, axis) do
    extent =
      dashboard.layout
      |> Enum.map(fn inst ->
        px = Layout.pixel(inst)

        case axis do
          :x -> int(px["fx"], 0) + int(px["fw"], 0)
          :y -> int(px["fy"], 0) + int(px["fh"], 0)
        end
      end)
      |> Enum.max(fn -> 0 end)

    # Floor the extent at 0 first — a tampered/legacy negative stored fx/fw could
    # make the extent (and so the upper bound) negative, and clamp(fx, 0, neg)
    # would then persist a negative position, violating the >= 0 invariant.
    min(max(extent, 0) + @free_max_px, @free_max_pos)
  end

  @doc """
  Free/pixel-canvas mode: set a widget's absolute pixel size (`fw`, `fh`), each
  clamped to `[@free_min_px, @free_max_px]`. A layout tweak — not activity-logged.
  """
  @spec resize_widget_px(Dashboard.t(), instance_id :: String.t(), integer(), integer()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def resize_widget_px(%Dashboard{} = dashboard, instance_id, fw, fh) do
    update_item(dashboard, instance_id, fn inst ->
      Layout.put_pixel(inst, %{
        "fw" => clamp(fw, @free_min_px, @free_max_px),
        "fh" => clamp(fh, @free_min_px, @free_max_px)
      })
    end)
  end

  @doc """
  Set a widget's view FOR ONE LAYOUT (stored on that layout's placement):
  designing the phone layout means choosing how each widget looks on the
  phone, without touching the other screens. Falls back to the instance
  default (`configure_widget/4`'s `:view`) where no override is stored —
  see `Layout.view/2`. A presentation tweak — not activity-logged.
  """
  @spec set_layout_view(Dashboard.t(), instance_id :: String.t(), String.t(), String.t()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def set_layout_view(%Dashboard{} = dashboard, instance_id, layout_id, view)
      when is_binary(layout_id) and is_binary(view) do
    case Enum.find(dashboard.layout, &(&1["id"] == instance_id)) do
      nil ->
        {:ok, dashboard}

      inst ->
        if valid_view?(inst, view) do
          # Store the override, then grow the placement on THIS layout to the
          # new view's minimum (text clock → analog needs more rows) — the
          # same growth configure_widget applies for instance-level switches.
          inst = Layout.put_placement(inst, layout_id, %{"view" => view})
          layout = swap_item(dashboard.layout, instance_id, inst)
          {min, _max} = Sizing.bounds(inst, layout_id)

          layout =
            swap_item(
              layout,
              instance_id,
              grow_on_layout(dashboard, inst, layout_id, min, layout)
            )

          save_layout(dashboard, layout)
        else
          {:ok, dashboard}
        end
    end
  end

  # A view may only be one the widget type declares — a crafted key would
  # otherwise persist and render as a silent fallback forever.
  defp valid_view?(inst, view) do
    case Registry.get(inst["widget_key"]) do
      %Widget{views: views} -> Enum.any?(views, &(&1.key == view))
      _ -> false
    end
  end

  @doc """
  Restack a pixel widget: `"front"` puts it above every other widget's z,
  `"back"` below. Overlap is allowed on the free canvas — z-order makes it
  deliberate. A layout tweak — not activity-logged.
  """
  @spec restack_widget_px(Dashboard.t(), instance_id :: String.t(), String.t()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def restack_widget_px(%Dashboard{} = dashboard, instance_id, dir)
      when dir in ["front", "back"] do
    others =
      for inst <- dashboard.layout, inst["id"] != instance_id do
        pixel_z(inst)
      end

    z =
      case {dir, others} do
        {_, []} -> 0
        {"front", zs} -> Enum.max(zs) + 1
        {"back", zs} -> Enum.min(zs) - 1
      end

    update_item(dashboard, instance_id, &Layout.put_pixel(&1, %{"z" => z}))
  end

  defp pixel_z(inst) do
    case Layout.pixel(inst)["z"] do
      z when is_integer(z) -> z
      _ -> 0
    end
  end

  @doc "Remove a widget instance by its instance id."
  @spec remove_widget(Dashboard.t(), instance_id :: String.t(), keyword()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def remove_widget(%Dashboard{} = dashboard, instance_id, opts \\ []) do
    layout = Enum.reject(dashboard.layout, &(&1["id"] == instance_id))

    dashboard
    |> save_layout(layout)
    |> log_on_ok("dashboard.widget_removed", opts, %{"instance_id" => instance_id})
  end

  @doc """
  Replace a single widget instance's settings map. Thin convenience alias for
  `configure_widget/4` (the canonical config API) — kept as public API so host
  code from earlier releases keeps working.
  """
  @spec update_widget_settings(Dashboard.t(), instance_id :: String.t(), map(), keyword()) ::
          {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def update_widget_settings(%Dashboard{} = dashboard, instance_id, settings, opts \\ []) do
    configure_widget(dashboard, instance_id, %{settings: settings}, opts)
  end

  @doc """
  Update a single widget instance's config — its `:settings` map, its selected
  `:view`, and/or its `:min_override` flag (opt out of the recommended minimum
  size: the resize floor drops to 1x1 and view-switch growth is skipped) — in
  one write. Logs a `dashboard.widget_configured` activity.
  """
  @spec configure_widget(
          Dashboard.t(),
          instance_id :: String.t(),
          %{
            optional(:settings) => map(),
            optional(:view) => String.t() | nil,
            optional(:min_override) => boolean()
          },
          keyword()
        ) :: {:ok, Dashboard.t()} | {:error, :stale | Ecto.Changeset.t()}
  def configure_widget(%Dashboard{} = dashboard, instance_id, attrs, opts \\ [])
      when is_map(attrs) do
    # Guard `settings` to a real map: a hostile scalar would be stored and later
    # crash the widget's `update/2` (BadMapError) on every render — a permanent
    # brick. A non-map settings value is coerced to an empty map.
    attrs =
      case attrs do
        %{settings: s} when not is_map(s) -> Map.put(attrs, :settings, %{})
        _ -> attrs
      end

    # Settings values must stay SCALAR: form params are attacker-controlled,
    # and a nested map (settings[body][x]=1) would persist and then crash the
    # widget's render on every later mount — a permanent brick.
    attrs =
      case attrs do
        %{settings: s} -> Map.put(attrs, :settings, scalar_settings(s))
        _ -> attrs
      end

    # A view not declared by the widget type is dropped (nil explicitly
    # clears back to the default view, which stays allowed).
    attrs =
      case attrs do
        %{view: v} when not is_nil(v) ->
          inst = Enum.find(dashboard.layout, &(&1["id"] == instance_id))

          if inst && valid_view?(inst, v), do: attrs, else: Map.delete(attrs, :view)

        _ ->
          attrs
      end

    layout =
      Enum.map(dashboard.layout, fn
        %{"id" => ^instance_id} = inst ->
          inst
          |> put_attr(attrs, :settings, "settings")
          |> put_attr(attrs, :view, "view")
          |> put_attr(attrs, :min_override, "min_override")
          |> put_binds(attrs)

        inst ->
          inst
      end)

    layout =
      if Map.has_key?(attrs, :view),
        do: grow_for_view(dashboard, layout, instance_id),
        else: layout

    dashboard
    |> save_layout(layout)
    |> log_on_ok("dashboard.widget_configured", opts, %{"instance_id" => instance_id})
  end

  # Keep only JSON-scalar values (and stringify atom keys) — the settings map
  # round-trips into widget renders that expect flat scalars.
  defp scalar_settings(settings) do
    settings
    |> Enum.filter(fn {_k, v} ->
      is_binary(v) or is_number(v) or is_boolean(v) or is_nil(v)
    end)
    |> Map.new(fn {k, v} -> {to_string(k), v} end)
  end

  # Where each context-bound setting gets its value FROM — stored beside
  # `settings`, never inside it (see `PhoenixKitDashboards.Binds`). A `"pin"`
  # source carries no id of its own: the id stays in the ordinary settings
  # field the form already submits, so pinning is exactly the pre-context
  # behaviour and needs no migration.
  defp put_binds(inst, %{binds: binds}) when is_map(binds) do
    Enum.reduce(binds, inst, fn {kind, source}, acc ->
      case source do
        "slot" -> Binds.put_bind(acc, kind, "slot")
        "viewer" -> Binds.put_bind(acc, kind, "viewer")
        # A pin is the absence of a bind, so an instance that never had one is
        # byte-identical to one explicitly pinned.
        _ -> Binds.put_bind(acc, kind, nil)
      end
    end)
  end

  defp put_binds(inst, _attrs), do: inst

  defp put_attr(inst, attrs, key, string_key) do
    case Map.fetch(attrs, key) do
      {:ok, value} -> Map.put(inst, string_key, value)
      :error -> inst
    end
  end

  # Switching to a view with a larger minimum (e.g. text clock → analog) grows
  # every stored placement of that instance to meet it — per layout, and only
  # where the grid has room: a blocked or edge-tight layout keeps its size (the
  # view still renders, just smaller than its ideal floor).
  defp grow_for_view(dashboard, layout, instance_id) do
    case Enum.find(layout, &(&1["id"] == instance_id)) do
      nil -> layout
      item -> swap_item(layout, instance_id, grow_all_layouts(dashboard, item, layout))
    end
  end

  defp grow_all_layouts(dashboard, item, layout) do
    # Per-layout: each layout may show a different view with its own minimum.
    Enum.reduce(Map.keys(item["bp"] || %{}), item, fn layout_id, item ->
      {min, _max} = Sizing.bounds(item, layout_id)
      grow_on_layout(dashboard, item, layout_id, min, layout)
    end)
  end

  defp swap_item(layout, instance_id, replacement) do
    Enum.map(layout, fn i -> if i["id"] == instance_id, do: replacement, else: i end)
  end

  defp grow_on_layout(dashboard, item, layout_id, min, _layout) do
    cols = grid_cols(dashboard, layout_id)
    p = Layout.placement(item, layout_id)
    orig_w = max(int(p["w"], 1), 1)
    orig_h = max(int(p["h"], 1), 1)
    w = max(orig_w, min(min.w, cols))
    h = max(orig_h, min.h)

    cond do
      w == orig_w and h == orig_h ->
        item

      is_integer(p["x"]) and is_integer(p["y"]) ->
        # It grows wherever its columns allow; a neighbour it now covers is
        # pushed down when the layout settles (every render and the next
        # write) — never a veto (codex, 2026-12-01).
        if p["x"] + w <= cols and p["y"] + h <= Grid.max_rows() do
          Layout.put_placement(item, layout_id, %{"w" => w, "h" => h})
        else
          item
        end

      true ->
        # Order-only legacy placement — no cells to collide with yet; the packer
        # places the grown span on next render.
        Layout.put_placement(item, layout_id, %{"w" => w, "h" => h})
    end
  end

  # Map `fun` over the instance with `instance_id`, then persist. The shared shape
  # for every geometry write, so a widget's placement is only ever touched in one
  # place (embedded per widget → no cross-map desync).
  defp update_item(dashboard, instance_id, fun) do
    layout =
      Enum.map(dashboard.layout, fn
        %{"id" => ^instance_id} = inst -> fun.(inst)
        inst -> inst
      end)

    save_layout(dashboard, layout)
  end

  # Persist a per-layout placement edit. The write is FORCED: materialize_grid
  # pre-mutates the struct in memory, so a plain change/2 would diff against
  # the materialized copy and silently skip persisting it whenever the edit's
  # final values equal the packed ones.
  defp save_pinned(dashboard, layout) do
    dashboard
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.force_change(:layout, layout)
    |> persist()
  end

  # ── Live sync + optimistic concurrency (the single write choke point) ──
  #
  # `persist/1` is the ONE place a dashboard mutation reaches the database, so
  # it owns two guarantees:
  #
  #   1. LIVE SYNC — on success it broadcasts the new state to every subscribed
  #      session, so a dashboard open on a TV re-renders the instant someone
  #      edits it from their laptop (`subscribe/1` + `{:dashboard_updated, _}`).
  #
  #   2. NO SILENT LOST UPDATES — an optimistic lock on a monotonic
  #      `config["rev"]` counter (compare-and-swap, so NO schema migration): the
  #      write only lands if `rev` is still what we read. A concurrent session
  #      that wrote first bumps `rev`, our CAS matches 0 rows, and we return
  #      `{:error, :stale}` instead of clobbering their edit — the LiveView
  #      re-syncs (and PubSub has already pushed it the winning state anyway).
  @topic_prefix "phoenix_kit_dashboards:"

  @doc "The PubSub topic carrying one dashboard's live updates."
  @spec topic(String.t()) :: String.t()
  def topic(uuid) when is_binary(uuid), do: @topic_prefix <> uuid

  @doc """
  Subscribe the caller to a dashboard's live updates. Delivers
  `{:dashboard_updated, %Dashboard{}}` on every edit and `{:dashboard_deleted,
  uuid}` when it's removed — the spine of live multi-session editing.
  """
  @spec subscribe(String.t()) :: :ok | {:error, term()}
  def subscribe(uuid) when is_binary(uuid) do
    PubSubHelper.subscribe(topic(uuid))
  rescue
    # A missing/misconfigured PubSub server (or a test env without one) must
    # not crash the mount — the page just loses live sync, not correctness.
    _ -> {:error, :pubsub_unavailable}
  end

  defp persist(%Ecto.Changeset{} = changeset) do
    with {:ok, _applied} <- Ecto.Changeset.apply_action(changeset, :update) do
      original = changeset.data
      expected = rev(original)

      base_config = Map.get(changeset.changes, :config, original.config || %{})
      new_config = Map.put(base_config, "rev", expected + 1)
      now = DateTime.truncate(DateTime.utc_now(), :second)

      set =
        changeset.changes
        |> Map.put(:config, new_config)
        |> Map.put(:updated_at, now)
        |> Map.to_list()

      {count, _} =
        Dashboard
        |> where([d], d.uuid == ^original.uuid)
        # Guard the ::int cast with a digit-only regex so a tampered/corrupt
        # non-numeric stored rev matches as 0 (like rev/1 treats it) instead of
        # raising an uncaught "invalid input syntax for integer" DB error.
        |> where(
          [d],
          fragment(
            "(case when (?->>'rev') ~ '^[0-9]+$' then (?->>'rev')::int else 0 end)",
            d.config,
            d.config
          ) == ^expected
        )
        |> repo().update_all(set: set)

      if count == 1 do
        updated = Ecto.Changeset.apply_changes(changeset)
        updated = %{updated | config: new_config, updated_at: now}
        broadcast(topic(updated.uuid), {:dashboard_updated, updated})
        {:ok, updated}
      else
        {:error, :stale}
      end
    end
  end

  defp rev(%Dashboard{config: config}) when is_map(config) do
    case Map.get(config, "rev") do
      n when is_integer(n) -> n
      _ -> 0
    end
  end

  defp rev(_), do: 0

  # Broadcast never crashes a mutation: a missing/misconfigured PubSub server
  # must not fail the write (the edit still persisted).
  defp broadcast(topic, message) do
    PubSubHelper.broadcast(topic, message)
    :ok
  rescue
    _ -> :ok
  end

  # A designed layout: stored explicit cells render verbatim; order-only
  # placements (pre-cells data, or none at all) pack into the remaining free
  # cells in `pos` order. Reading-order output.
  defp resolve_designed(dashboard, layout_id, derive? \\ true) do
    cols = grid_cols(dashboard, layout_id)
    rows = Grid.max_rows()

    entries =
      dashboard.layout
      |> Enum.with_index()
      |> Enum.map(fn {item, idx} ->
        placement =
          item
          |> Layout.placement(layout_id)
          |> Map.put_new("pos", idx)
          |> default_span(item, layout_id)
          |> normalize_span()

        {item, placement}
      end)

    {placed, unplaced} =
      Enum.split_with(entries, fn {_item, p} -> is_integer(p["x"]) and is_integer(p["y"]) end)

    packed =
      case derive? && unplaced != [] && Layouts.source_id(dashboard, layout_id) do
        source when is_binary(source) ->
          derive_from(dashboard, source, unplaced, placed, layout_id, cols, rows)

        _ ->
          pack_in_order(unplaced, placed, cols, rows)
      end

    # Overlaps (only in tampered or legacy data) resolve downward; gaps stay
    # (free placement). Stored that way on the first edit (materialize_grid
    # pins exactly this).
    resolved = placed ++ packed
    items = Map.new(resolved, fn {item, _p} -> {item["id"], item} end)

    resolved
    |> Enum.map(fn {item, p} -> {item["id"], p} end)
    |> Grid.settle(cols)
    |> Enum.map(fn {id, p} -> {Map.fetch!(items, id), p} end)
    |> Enum.sort_by(fn {_item, p} -> {p["y"], p["x"], p["pos"]} end)
  end

  # Pack the order-only widgets (in `pos` order, at their type's default
  # span) around the already-placed ones, then re-pair each with its item.
  defp pack_in_order(unplaced, placed, cols, rows) do
    sorted = Enum.sort_by(unplaced, fn {_item, p} -> p["pos"] end)

    sorted
    |> Enum.map(fn {_item, p} -> p end)
    |> Grid.pack(Enum.map(placed, fn {_i, p} -> p end), cols, rows)
    |> then(&Enum.zip(sorted, &1))
    |> Enum.map(fn {{item, _p}, p2} -> {item, p2} end)
  end

  # A size not (yet) arranged for these widgets takes them from its source
  # layout (Computer, normally): in the source's reading order, each width
  # scaled to this layout's columns (never under the widget's minimum, never
  # over the board), the height kept, flowed into full-width rows BELOW everything already
  # arranged here — so a widget added on another size appears at the bottom,
  # and a size nobody arranged reads like a narrower copy of the source.
  defp derive_from(dashboard, source, unplaced, placed, layout_id, cols, _rows) do
    src_cols = grid_cols(dashboard, source)

    src =
      dashboard
      |> resolve_designed(source, false)
      |> Map.new(fn {item, p} -> {item["id"], p} end)

    floor = Grid.below_all(Enum.map(placed, fn {_i, p} -> p end))

    sorted =
      unplaced
      |> Enum.map(fn {item, p} ->
        s = Map.get(src, item["id"], p)
        {min, _max} = Sizing.bounds(item, layout_id)
        w = round(int(s["w"], 1) * cols / src_cols)
        w = w |> max(min(min.w, cols)) |> min(cols) |> max(1)
        h = s["h"] |> int(1) |> max(min.h)

        {item,
         Map.merge(p, %{"w" => w, "h" => h, "hidden" => s["hidden"] == true, "min_w" => min.w}),
         s}
      end)
      |> Enum.sort_by(fn {_item, p, s} -> {int(s["y"], 0), int(s["x"], 0), p["pos"]} end)

    sorted
    |> Enum.map(fn {_item, p, _s} -> p end)
    |> flow_rows(cols, floor, cols < src_cols)
    |> Enum.map(&Map.delete(&1, "min_w"))
    |> then(&Enum.zip(sorted, &1))
    |> Enum.map(fn {{item, _p, _s}, p2} -> {item, p2} end)
  end

  # Lays the derived widgets out in rows, in order: a widget joins the row
  # while it fits. A row is stretched to the board's width, its spare columns
  # shared out from the left, when the next widget did not fit in it or what
  # is left is narrower than any widget's minimum (`"min_w"`) — so no row ends
  # in a gap nothing could use (Max, 2026-12-21: on a phone every widget sat
  # 12 of 16 columns wide, on an iPad rows ended in a gap), while a small
  # widget alone on a wide board keeps its size. The next row starts under
  # the tallest widget of the last one. On a size narrower than its source
  # (`fill_last?`, an iPad or a phone from Computer) the last row fills the
  # width too. A hidden widget takes no room: it waits at the start of the
  # row it falls in.
  @doc false
  def flow_rows(spans, cols, top \\ 0, fill_last? \\ false) do
    {rows, current} = Enum.reduce(spans, {[], []}, &flow_into_row(&1, &2, cols))

    narrowest =
      spans
      |> Enum.reject(&(&1["hidden"] == true))
      |> Enum.map(&(&1["min_w"] || 1))
      |> Enum.min(fn -> 1 end)

    closed = length(rows)

    (rows ++ [current])
    |> Enum.with_index()
    |> Enum.reject(fn {row, _i} -> row == [] end)
    |> Enum.map_reduce(top, fn {row, i}, y ->
      shown = Enum.reject(row, & &1["hidden"])
      left = max(cols - Enum.sum(Enum.map(shown, & &1["w"])), 0)
      spare = if i < closed or fill_last? or left < narrowest, do: left, else: 0
      height = shown |> Enum.map(& &1["h"]) |> Enum.max(fn -> 0 end)
      {place_row(row, y, spare, max(length(shown), 1), cols), y + height}
    end)
    |> elem(0)
    |> List.flatten()
  end

  defp flow_into_row(%{"hidden" => true} = p, {rows, row}, _cols), do: {rows, row ++ [p]}

  defp flow_into_row(p, {rows, row}, cols) do
    used = row |> Enum.reject(& &1["hidden"]) |> Enum.map(& &1["w"]) |> Enum.sum()
    if row == [] or used + p["w"] <= cols, do: {rows, row ++ [p]}, else: {rows ++ [row], [p]}
  end

  # One row at `y`, left to right; `spare` columns shared out, one more to
  # each of the first `rem(spare, n)`.
  defp place_row(row, y, spare, n, cols) do
    {placed, _x, _i} =
      Enum.reduce(row, {[], 0, 0}, fn
        %{"hidden" => true} = p, {acc, x, i} ->
          {[Map.merge(p, %{"x" => 0, "y" => y}) | acc], x, i}

        p, {acc, x, i} ->
          extra = div(spare, n) + if(i < rem(spare, n), do: 1, else: 0)
          w = min(p["w"] + extra, cols)
          {[Map.merge(p, %{"x" => x, "y" => y, "w" => w}) | acc], x + w, i + 1}
      end)

    Enum.reverse(placed)
  end

  # Resolved placements are the RENDER contract ("exactly what
  # resolve_items renders") — normalize the spans to floored integers so a
  # legacy/tampered row storing "w"/"h" as strings can't leak type-unstable
  # geometry to consumers (grow_on_layout's no-growth branch deliberately
  # leaves storage untouched, so normalization must happen here). x/y are
  # NOT coerced: their integer-ness is the placed-vs-order-only
  # discriminator in resolve_designed's split.
  defp normalize_span(placement) do
    placement
    |> then(fn p ->
      if Map.has_key?(p, "w"), do: Map.update!(p, "w", &max(int(&1, 1), 1)), else: p
    end)
    |> then(fn p ->
      if Map.has_key?(p, "h"), do: Map.update!(p, "h", &max(int(&1, 1), 1)), else: p
    end)
  end

  # A widget with no stored span for this layout packs at its TYPE's default
  # size (layouts are independent — no cross-layout derivation). Layout's own
  # w/h fallback only ever shows for widgets whose module is uninstalled.
  defp default_span(placement, item, layout_id) do
    stored = get_in(item, ["bp", layout_id]) || %{}

    case Registry.get(item["widget_key"]) do
      %Widget{default_size: default} ->
        placement
        |> then(&if Map.has_key?(stored, "w"), do: &1, else: Map.put(&1, "w", default.w))
        |> then(&if Map.has_key?(stored, "h"), do: &1, else: Map.put(&1, "h", default.h))

      nil ->
        placement
    end
  end

  # Before ANY grid edit at `layout_id`, pin every widget's currently-resolved placement
  # (explicit cells included) into that layout — so editing one widget can't
  # shift the others (they're anchored where the user sees them), whether the
  # layout was deriving or holds pre-cells order-only data. No-op once every
  # widget has stored cells.
  defp materialize_grid(%Dashboard{} = dashboard, layout_id) do
    if grid_materialized?(dashboard, layout_id) do
      dashboard
    else
      resolved = Map.new(resolve_items(dashboard, layout_id), fn {item, p} -> {item["id"], p} end)

      %{
        dashboard
        | layout: Enum.map(dashboard.layout, &materialize_item(&1, layout_id, resolved))
      }
    end
  end

  defp grid_materialized?(dashboard, layout_id) do
    Enum.all?(dashboard.layout, fn item ->
      p = get_in(item, ["bp", layout_id])
      is_map(p) and is_integer(p["x"]) and is_integer(p["y"])
    end)
  end

  defp materialize_item(item, layout_id, resolved) do
    case resolved[item["id"]] do
      nil -> item
      placement -> Layout.put_placement(item, layout_id, placement)
    end
  end

  # The first free pixel row below every placed widget, so a new pixel-canvas
  # widget stacks under the others instead of overlapping.
  defp next_pixel_y([]), do: 0

  defp next_pixel_y(layout) do
    layout
    |> Enum.map(fn inst ->
      px = Layout.pixel(inst)
      int(px["fy"], 0) + int(px["fh"], 0)
    end)
    |> Enum.max(fn -> 0 end)
    |> Kernel.+(16)
  end

  # Clamp + integer coercion delegate to the single Lattice implementation (was
  # a divergent local copy — see Sizing / Lattice for the consolidation).
  defp clamp(value, lo, hi), do: Lattice.clamp(value, lo, hi)
  defp int(v, default), do: Lattice.to_int(v, default)

  # Log a business-level activity on the {:ok, dashboard} branch only, passing
  # through the original result. Core's log never raises, so a logging failure
  # never crashes the mutation. save_layout/2 stays unlogged — it is the
  # drag/resize hot path.
  defp log_on_ok(result, action, opts, extra_metadata \\ %{})

  defp log_on_ok({:ok, %Dashboard{} = dashboard} = result, action, opts, extra_metadata) do
    metadata =
      %{"title" => dashboard.title, "scope" => dashboard.scope}
      |> Map.merge(extra_metadata)
      |> Map.merge(Keyword.get(opts, :log_extra, %{}))

    PhoenixKit.Activity.log("dashboards", action,
      actor_uuid: Keyword.get(opts, :actor_uuid),
      resource_type: "dashboard",
      resource_uuid: dashboard.uuid,
      metadata: metadata
    )

    result
  end

  defp log_on_ok(result, _action, _opts, _extra_metadata), do: result

  defp repo, do: RepoHelper.repo()
end
