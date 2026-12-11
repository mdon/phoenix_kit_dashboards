defmodule PhoenixKitDashboards.Widgets.WorldClockWidget do
  @moduledoc """
  Built-in "World clock" widget: several places at a glance, built from the
  same components as the clock (`frame/1`, `live_time/1`, `dial/1`).

  Each place is a row: its name, the day there against the viewer's
  ("tomorrow", `live_time :day_rel`), its lead over the viewer ("+7h",
  `:offset_diff`), a moon from 20:00 to 06:00 there, and the time. Larger
  boxes add the seconds. The browser keeps every time; there is no server
  tick.

  ## Views

    * `"normal"` — a list, in the board's sans.
    * `"digital"` — the same list in a monospace face.
    * `"analog"` — a small dial per place, side by side (two per row in a
      tall box); a box too low for dials shows the list.

  ## Settings

  `label` (a title, e.g. "Offices"; empty for none), `city_1` … `city_6`
  (stored zone values, see `PhoenixKitDashboards.Zones`; empty leaves the
  slot out, a repeated place is shown once), `format` (`"auto"`, `"24h"`,
  `"12h"`).
  """
  use Phoenix.LiveComponent
  use Gettext, backend: PhoenixKitDashboards.Gettext

  import PhoenixKitDashboards.Components
  import PhoenixKitWeb.Components.Core.Icon

  alias PhoenixKitDashboards.Zones

  @slots 6

  @doc "The settings keys of the places, in order."
  @spec city_keys() :: [String.t()]
  def city_keys, do: for(i <- 1..@slots, do: "city_#{i}")

  @doc "The choices for one place: none, then `Zones.options/0`."
  @spec city_options() :: list()
  def city_options, do: [{"—", ""} | Zones.options()]

  @impl true
  def update(assigns, socket) do
    settings = if is_map(assigns[:settings]), do: assigns[:settings], else: %{}

    cities =
      city_keys()
      |> Enum.map(&string(settings[&1], ""))
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq_by(&Zones.resolve/1)
      |> Enum.map(fn value ->
        zone = Zones.resolve(value)
        %{value: value, name: Zones.display_name(zone) || gettext("Your time")}
      end)

    label = string(settings["label"], "")

    {:ok,
     assign(socket,
       id: assigns.id,
       view: view(assigns[:view]),
       label: if(label == "", do: nil, else: label),
       hour_cycle: string(settings["format"], "auto"),
       cities: cities
     )}
  end

  defp view(v) when v in ["normal", "digital", "analog"], do: v
  defp view(_v), do: "normal"

  defp string(v, _default) when is_binary(v), do: String.trim(v)
  defp string(_v, default), do: default

  @impl true
  def render(assigns) do
    ~H"""
    <div class="card bg-base-100 h-full overflow-hidden">
      <.frame
        id={@id <> "-frame"}
        label={@label}
        icon={@label && "hero-globe-alt"}
        state={if @cities == [], do: :empty, else: :ok}
        state_message={gettext("Pick places in the widget's settings.")}
      >
        <div
          class={["pk-wc", "pk-wc--#{@view}"]}
          style={"--pk-n: #{max(length(@cities), 1)}"}
          role="list"
          aria-label={@label || gettext("World clock")}
        >
          <div :for={{city, i} <- Enum.with_index(@cities)} class="pk-wc-row" role="listitem">
            <.dial :if={@view == "analog"} id={"#{@id}-dial-#{i}"} zone={city.value} />
            <div class="pk-wc-name">
              <span class="pk-wc-city" title={city.name}>{city.name}</span>
              <span class="pk-wc-meta">
                <.live_time id={"#{@id}-day-#{i}"} format={:day_rel} zone={city.value} />
                <.live_time id={"#{@id}-diff-#{i}"} format={:offset_diff} zone={city.value} />
              </span>
            </div>
            <div class="pk-wc-time">
              <.icon name="hero-moon" class="pk-wc-night" />
              <.live_time
                id={"#{@id}-time-#{i}"}
                format={:time}
                zone={city.value}
                hour_cycle={@hour_cycle}
              />
            </div>
          </div>
        </div>
      </.frame>
    </div>
    """
  end
end
