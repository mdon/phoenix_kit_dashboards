defmodule PhoenixKitDashboards.Widgets.CountdownWidget do
  @moduledoc """
  Built-in "Countdown" widget: the time left until a moment ("12 days
  04:03:12"), built from the same components as the clock (`frame/1`,
  `live_time/1` with `:countdown` and `:datetime`).

  The moment is stored as the wall time where it happens
  (`"2026-12-24T18:00"`, what the settings' date-and-time field gives) plus
  a zone; the BROWSER turns it into an instant with its own zone database,
  so daylight saving is right without one on the server. Once it is past,
  the widget either counts the time since (`after: "count_up"`) or shows a
  message (`after: "message"`).

  Detail follows the box's real size: the countdown alone, then the
  seconds, the label, "Time left" with the moment's date, and the days
  spelled out.

  ## Views

    * `"normal"` — in the board's sans.
    * `"digital"` — in a monospace face.

  ## Settings

  `label` (what is coming, e.g. "Launch"), `target` (`"YYYY-MM-DDTHH:MM"`),
  `timezone` (the zone `target` is in; default the viewer's own),
  `after` (`"count_up"` | `"message"`), `message` (empty: "It's time!").
  """
  use Phoenix.LiveComponent
  use Gettext, backend: PhoenixKitDashboards.Gettext

  import PhoenixKitDashboards.Components

  alias PhoenixKitDashboards.Zones

  @impl true
  def update(assigns, socket) do
    settings = if is_map(assigns[:settings]), do: assigns[:settings], else: %{}
    target = string(settings["target"], "")
    zone_value = string(settings["timezone"], "local")
    label = string(settings["label"], "")
    message = string(settings["message"], "")
    after_mode = string(settings["after"], "count_up")

    {:ok,
     assign(socket,
       id: assigns.id,
       view: if(assigns[:view] == "digital", do: "digital", else: "normal"),
       target: if(parse_wall(target), do: target),
       zone_value: zone_value,
       place: Zones.display_name(Zones.resolve(zone_value)),
       label: if(label == "", do: nil, else: label),
       after_mode: if(after_mode == "message", do: "message", else: "count_up"),
       message: if(message == "", do: gettext("It's time!"), else: message)
     )}
  end

  defp string(v, _default) when is_binary(v), do: String.trim(v)
  defp string(_v, default), do: default

  @impl true
  def render(assigns) do
    ~H"""
    <div class="card bg-base-100 h-full overflow-hidden">
      <.frame
        id={@id <> "-frame"}
        state={if @target, do: :ok, else: :empty}
        state_message={gettext("Set the date and time in the widget's settings.")}
      >
        <div
          :if={@target}
          class={[
            "pk-cd",
            "pk-cd--#{@view}",
            "pk-cd--#{@after_mode}",
            @label && "pk-cd--labelled"
          ]}
          role="group"
          aria-label={@label || gettext("Countdown")}
        >
          <div :if={@label} class="pk-cd-label">{@label}</div>
          <div class="pk-cd-caption">
            <span class="pk-cd-left">{gettext("Time left")}</span>
            <span class="pk-cd-since">{gettext("Time since")}</span>
          </div>
          <div class="pk-cd-digits">
            <.live_time id={@id <> "-cd"} format={:countdown} zone={@zone_value} at_wall={@target} />
          </div>
          <div class="pk-cd-done">{@message}</div>
          <div class="pk-cd-meta">
            <.live_time id={@id <> "-at"} format={:datetime} zone={@zone_value} at_wall={@target} />
            <span :if={@place}>· {@place}</span>
          </div>
        </div>
      </.frame>
    </div>
    """
  end
end
