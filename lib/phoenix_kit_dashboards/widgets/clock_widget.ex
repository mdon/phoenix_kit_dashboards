defmodule PhoenixKitDashboards.Widgets.ClockWidget do
  @moduledoc """
  Built-in "Clock" widget — the first widget made the components way
  (`PhoenixKitDashboards.Components`; the boss, 2026-12-11: refine one widget
  until it looks good, reusing parts other widgets will share).

  ## Views

    * `"normal"` — the time in the board's sans, with the date under it.
    * `"digital"` — the same in a monospace face, for a wall display.
    * `"analog"` — a dial; on a wide box the digital time sits beside it.

  Each view renders every level of detail and the box's REAL size decides
  what shows (`@container pkw` rules in `kit_styles/1`): a small clock is the
  time alone, larger ones add the seconds, the label, a short and then a long
  date. Type grows with the box but never below a readable floor.

  ## Time

  The browser keeps the time (`live_time/1`, the `DashboardLiveTime` and
  `DashboardClockFace` hooks) in the clock's zone and the viewer's language:
  no server tick, a sweeping second hand, daylight saving handled by the
  browser's own zone database. A new clock shows the viewer's own time
  (`"local"`); a stored fixed offset (`"UTC+2"`, what clocks used before)
  keeps working and says it has no daylight saving. See
  `PhoenixKitDashboards.Zones`.

  ## Settings

  `label` (empty: the city's name, "UTC" or the offset; nothing for the
  viewer's own time), `timezone`, `show_timezone` (the live offset, "GMT+2"),
  `format` (`"auto"` follows the viewer's language, or `"24h"` / `"12h"`).
  """
  use Phoenix.LiveComponent
  use Gettext, backend: PhoenixKitDashboards.Gettext

  import PhoenixKitDashboards.Components

  alias PhoenixKitDashboards.Zones

  @doc "The timezone choices for the settings select (`Zones.options/0`)."
  @spec timezone_options() :: list()
  def timezone_options, do: Zones.options()

  @impl true
  def update(assigns, socket) do
    settings = assigns[:settings] || %{}
    zone_value = string(settings["timezone"], "local")
    zone = Zones.resolve(zone_value)
    hour_cycle = string(settings["format"], "auto")
    show_tz = settings["show_timezone"] in [true, "true"]

    {:ok,
     assign(socket,
       id: assigns.id,
       view: view(assigns[:view]),
       zone_value: zone_value,
       zone: zone,
       hour_cycle: hour_cycle,
       label: label(string(settings["label"], ""), zone, show_tz),
       show_tz: show_tz,
       snap: snapshot(zone)
     )}
  end

  defp view(v) when v in ["normal", "digital", "analog"], do: v
  defp view(_v), do: "normal"

  defp string(v, _default) when is_binary(v), do: String.trim(v)
  defp string(_v, default), do: default

  # An explicit label wins; otherwise the place the clock shows. The viewer's
  # own time needs no name on their own screen, and UTC or a fixed offset
  # needs none when the offset line already says it ("UTC+2" over "GMT+2").
  defp label("", zone, show_tz), do: default_label(zone, show_tz)
  defp label(label, _zone, _show_tz), do: label

  defp default_label(:local, _show_tz), do: nil
  defp default_label({:iana, "UTC"}, true), do: nil
  defp default_label({:iana, "UTC"}, false), do: "UTC"
  defp default_label({:offset, _m}, true), do: nil
  defp default_label({:offset, m}, false), do: utc_label(m)

  # A curated city by its translated name; any other zone by its own last
  # part ("Pacific/Chatham" is "Chatham"), so a configured zone is never
  # mistaken for the viewer's own time.
  defp default_label({:iana, name} = zone, _show_tz) do
    case Zones.city(zone) do
      nil -> name |> String.split("/") |> List.last() |> String.replace("_", " ")
      city -> Gettext.gettext(PhoenixKitDashboards.Gettext, city)
    end
  end

  # "UTC+2" as stored, rebuilt from the minutes (the stored text could be
  # "UTC+02:00").
  defp utc_label(m), do: String.replace(offset_label(m), "GMT", "UTC")

  @impl true
  def render(assigns) do
    ~H"""
    <div class="card bg-base-100 h-full overflow-hidden">
      <.frame id={@id <> "-frame"}>
        <div
          class={["pk-clock", "pk-clock--#{@view}", @label && "pk-clock--labelled"]}
          role="group"
          aria-label={@label || gettext("Clock")}
        >
          <.face :if={@view == "analog"} id={@id <> "-face"} zone={@zone_value} snap={@snap} />
          <div class="pk-clock-text">
            <div :if={@label} class="pk-clock-label">{@label}</div>
            <div class="pk-clock-digits">
              <.live_time id={@id <> "-time"} format={:time} zone={@zone_value} hour_cycle={@hour_cycle} />
            </div>
            <div class="pk-clock-meta">
              <.live_time id={@id <> "-ds"} format={:date_short} zone={@zone_value} class="pk-clock-date-short" />
              <.live_time id={@id <> "-dl"} format={:date_long} zone={@zone_value} class="pk-clock-date-long" />
              <.live_time
                :if={@show_tz}
                id={@id <> "-tz"}
                format={:offset}
                zone={@zone_value}
                class="pk-clock-zone"
              />
            </div>
          </div>
        </div>
      </.frame>
    </div>
    """
  end

  # The dial. The hands turn by CSS animation from the phase the server writes
  # (`--pk-h/m/s`: seconds into the half-day, hour, minute), so a re-render or
  # a page without JavaScript still shows the right time and keeps moving; the
  # `DashboardClockFace` hook re-phases them from the browser's clock in the
  # clock's zone on connect, on waking and at daylight-saving changes.
  attr(:id, :string, required: true)
  attr(:zone, :string, required: true)
  attr(:snap, :map, required: true)

  defp face(assigns) do
    w = assigns.snap.wall
    s = w.second + elem(w.microsecond, 0) / 1_000_000

    assigns =
      assign(assigns,
        resolved: Zones.resolve(assigns.zone),
        phase:
          "--pk-h: #{Float.round(rem(w.hour, 12) * 3600 + w.minute * 60 + s, 3)}; " <>
            "--pk-m: #{Float.round(w.minute * 60 + s, 3)}; --pk-s: #{Float.round(s, 3)};",
        ticks: for(i <- 0..59, do: {i * 6, rem(i, 5) == 0, rem(i, 15) == 0})
      )

    ~H"""
    <div
      id={@id}
      class="pk-clock-face"
      phx-hook="DashboardClockFace"
      data-zone={face_zone(@resolved)}
      data-offset={face_offset(@resolved)}
      style={@phase}
      aria-hidden="true"
    >
      <span
        :for={{deg, major, cardinal} <- @ticks}
        class={["pk-tick", major && "pk-tick--major", cardinal && "pk-tick--card"]}
        style={"transform: rotate(#{deg}deg)"}
      ></span>
      <span class="pk-hand pk-hand--h"></span>
      <span class="pk-hand pk-hand--m"></span>
      <span class="pk-hand pk-hand--s"></span>
      <span class="pk-face-hub"></span>
    </div>
    """
  end

  defp face_zone(:local), do: "local"
  defp face_zone({:iana, name}), do: name
  defp face_zone({:offset, _m}), do: "offset"

  defp face_offset({:offset, m}), do: m
  defp face_offset(_zone), do: nil
end
