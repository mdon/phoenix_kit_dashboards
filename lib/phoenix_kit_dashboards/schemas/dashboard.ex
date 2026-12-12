defmodule PhoenixKitDashboards.Schemas.Dashboard do
  @moduledoc """
  A dashboard page: an ordered set of placed widgets owned by a user (personal)
  or by the system / a role (shared).

  The `layout` field is a JSONB list of **widget instances** — read-whole,
  write-whole, mirroring `phoenix_kit_crm`'s per-user `view_config` precedent.
  **Geometry is embedded per widget** (see `PhoenixKitDashboards.Layout`) so
  add/remove is atomic. Each instance is a map:

      %{
        "id"         => "<uuid>",                  # instance id (unique within the dashboard)
        "widget_key" => "emails.deliverability",   # which catalog widget type
        "view"       => "detailed",                # selected render variant, or nil
        "settings"   => %{ ... },                  # per-instance customizations
        "pixel"      => %{"fx" => .., "fy" => .., "fw" => .., "fh" => ..},  # pixel canvas (px)
        "bp"         => %{"l1" => %{"x" => 0, "y" => 0, "w" => 16, "h" => 8, "hidden" => false, "pos" => 0}, ...}
      }                                            # grid: per-LAYOUT cells/span/visibility

  Grid dashboards place each widget at explicit lattice cells per named
  layout — `%{x, y, w, h, hidden, pos}` under `"bp"`, keyed by the layout id
  (see `PhoenixKitDashboards.Lattice` for the 25px screenful lattice). Pixel
  dashboards use `pixel` (absolute px + z-order). The `config` JSONB column
  holds dashboard-level state: `"type"` (`"grid"` | `"pixel"`, fixed at
  creation), the ordered `"layouts"` list — screen sizes,
  `[%{"id", "name", "cols", "rows", "min_width", "width"}]` (see
  `PhoenixKitDashboards.Layouts`) — and `"sizes"`, the flag marking that list
  as sized.

  ## Scope

  - `"personal"` — `owner_user_uuid` set; private to that user.
  - `"system"`   — `owner_user_uuid` nil; visible to everyone (admin-authored).
  - `"role"`     — `role_uuid` set; visible to members of that role.
  """
  use Ecto.Schema
  use PhoenixKit.SchemaPrefix

  import Ecto.Changeset

  alias PhoenixKit.Utils.Slug

  @primary_key {:uuid, UUIDv7, autogenerate: true}
  @foreign_key_type :binary_id

  @scopes ~w(personal system role)

  # Single shape authority for `PhoenixKitDashboards.Migrations` — these widths
  # coincide with core's V133 baseline shape, which `ExpectedSchema` audits;
  # changing one is a chain version (V2+), never a second hard-coded number in
  # the migration DDL (mirrors `ConsentLog.column_widths/0` in phoenix_kit_legal).
  @column_widths %{title: 255, slug: 255, scope: 20}

  # A dashboard's TYPE is fixed at creation: "grid" (screenful lattice) or
  # "pixel" (a free-placement canvas). Replaces the old per-dashboard "mode"
  # toggle; legacy `config["mode"]` ("grid"/"free") maps to it.
  @types ~w(pixel grid)
  @default_type "grid"

  @type t :: %__MODULE__{
          uuid: String.t() | nil,
          title: String.t() | nil,
          slug: String.t() | nil,
          owner_user_uuid: String.t() | nil,
          role_uuid: String.t() | nil,
          scope: String.t(),
          layout: [map()],
          config: map(),
          is_default: boolean(),
          position: integer(),
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  schema "phoenix_kit_dashboards" do
    field(:title, :string)
    field(:slug, :string)
    field(:owner_user_uuid, :binary_id)
    field(:role_uuid, :binary_id)
    field(:scope, :string, default: "personal")
    field(:layout, {:array, :map}, default: [])
    # Dashboard-level config (JSONB): "type" ("grid"|"pixel") + the named
    # "layouts" list.
    field(:config, :map, default: %{})
    field(:is_default, :boolean, default: false)
    field(:position, :integer, default: 0)

    timestamps(type: :utc_datetime)
  end

  @doc """
  The `character varying(N)` widths `PhoenixKitDashboards.Migrations` builds
  its `CREATE TABLE`/`ADD COLUMN` DDL from — the single source of truth so the
  migration chain, this schema, and core's `ExpectedSchema` manifest can never
  independently disagree on a number.
  """
  @spec column_widths() :: %{atom() => pos_integer()}
  def column_widths, do: @column_widths

  @doc "Changeset for creating / updating a dashboard's metadata."
  @spec changeset(t() | Ecto.Changeset.t(), map()) :: Ecto.Changeset.t()
  def changeset(dashboard, attrs) do
    dashboard
    |> cast(attrs, [
      :title,
      :slug,
      :owner_user_uuid,
      :role_uuid,
      :scope,
      :layout,
      :config,
      :is_default,
      :position
    ])
    |> validate_required([:title, :scope])
    |> validate_inclusion(:scope, @scopes)
    |> validate_scope_target()
    |> maybe_put_slug()
    # Report the [owner_user_uuid, slug] uniqueness violation on :slug so the
    # context can detect a slug clash and retry with a suffix.
    |> unique_constraint(:slug, name: :phoenix_kit_dashboards_owner_slug_index)
  end

  @doc "Changeset that only replaces the layout (the hot path during editing)."
  @spec layout_changeset(t(), [map()]) :: Ecto.Changeset.t()
  def layout_changeset(dashboard, layout) when is_list(layout) do
    change(dashboard, layout: layout)
  end

  @doc "Changeset that only replaces the config map."
  @spec config_changeset(t(), map()) :: Ecto.Changeset.t()
  def config_changeset(dashboard, config) when is_map(config) do
    change(dashboard, config: config)
  end

  @doc """
  The dashboard's fixed **type** — `"grid"` (screenful lattice) or `"pixel"`
  (free canvas). Reads `config["type"]`, falling back to the legacy
  `config["mode"]` (`"free"` → `"pixel"`), defaulting to `"grid"`.
  """
  @spec type(t()) :: String.t()
  def type(%__MODULE__{config: config}) do
    case config do
      %{"type" => t} when t in @types -> t
      %{"mode" => "free"} -> "pixel"
      %{"mode" => "grid"} -> "grid"
      _ -> @default_type
    end
  end

  @doc """
  Internal render mode — `"free"` (pixel canvas) or `"grid"` — derived from the
  dashboard `type/1`. Kept as the builder's rendering switch; the user-facing
  concept is `type/1` (chosen at creation).
  """
  @spec layout_mode(t()) :: String.t()
  def layout_mode(%__MODULE__{} = dashboard) do
    case type(dashboard) do
      "pixel" -> "free"
      _ -> "grid"
    end
  end

  # A scope must point at its audience — a "personal" dashboard without an owner
  # (or a "role" one without a role) would be visible to nobody, an orphan row
  # that only ever counts against slugs. Reject it at write time instead.
  defp validate_scope_target(changeset) do
    case get_field(changeset, :scope) do
      "personal" -> validate_required(changeset, [:owner_user_uuid])
      "role" -> validate_required(changeset, [:role_uuid])
      _ -> changeset
    end
  end

  defp maybe_put_slug(changeset) do
    case get_field(changeset, :slug) do
      nil ->
        title = get_field(changeset, :title) || ""
        put_change(changeset, :slug, slugify(title))

      _ ->
        changeset
    end
  end

  @doc """
  Slugify a title (lowercase, dashes, romanized), falling back to `"dashboard"`
  for a blank result. The `[owner_user_uuid, slug]` pair is unique, so the context
  suffixes on collision.

  Scripts core does not romanize (Greek, CJK, …) still reduce to the
  `"dashboard"` fallback — the slug is a readability aid, not an identifier.
  """
  @spec slugify(String.t()) :: String.t()
  def slugify(title) do
    # Core's rule, not a local copy. The pipeline this replaced deleted every
    # non-ASCII character, so a Cyrillic name produced an EMPTY slug and German
    # lost its umlauts. `transliterate: true` is REQUIRED — it defaults to
    # false, and without it Slug.slugify/2 strips non-ASCII exactly like the
    # local pipeline did, making this delegation a no-op.
    case Slug.slugify(title, transliterate: true) do
      "" -> "dashboard"
      slug -> slug
    end
  end
end
