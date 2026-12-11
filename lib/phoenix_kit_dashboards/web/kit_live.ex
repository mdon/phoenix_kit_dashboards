defmodule PhoenixKitDashboards.Web.KitLive do
  @moduledoc """
  The widget kit page (`dashboards/kit`, for `dashboards.manage`): every
  shared component and every widget made from them, at a fixed range of box
  sizes, in the light and the dark theme. It is where a component is refined
  and where its before/after screenshots are taken — a widget is not done
  until it looks right in every box here (see "Widget components" in
  AGENTS.md).

  The boxes are fixed in px rather than board cells: a board's column width
  changes with the screen, and a component must look right at the box size,
  whatever produced it.
  """

  use PhoenixKitWeb, :live_view
  use Gettext, backend: PhoenixKitDashboards.Gettext

  import PhoenixKitDashboards.Components

  alias PhoenixKitDashboards.Web.Helpers
  alias PhoenixKitDashboards.Widgets.ClockWidget
  alias PhoenixKitDashboards.Widgets.CountdownWidget
  alias PhoenixKitDashboards.Widgets.WorldClockWidget

  # {name, width px, height px}
  @boxes [
    {"tiny", 96, 56},
    {"small", 150, 84},
    {"medium", 240, 130},
    {"large", 360, 210},
    {"wide", 560, 170},
    {"tall", 200, 300},
    {"wall", 640, 400},
    {"narrow", 72, 200},
    {"strip", 400, 65}
  ]

  # {title, widget, view, settings} — every widget made from the components.
  defp samples do
    now = DateTime.utc_now()
    wall = fn seconds -> now |> DateTime.add(seconds) |> Calendar.strftime("%Y-%m-%dT%H:%M") end

    world = %{
      "city_1" => "local",
      "city_2" => "Europe/London",
      "city_3" => "America/New_York",
      "city_4" => "Asia/Tokyo"
    }

    [
      {"Clock", ClockWidget, "normal", %{"timezone" => "local"}},
      {"Clock", ClockWidget, "normal",
       %{"timezone" => "Europe/Tallinn", "show_timezone" => true}},
      {"Clock", ClockWidget, "digital",
       %{"timezone" => "America/New_York", "format" => "12h", "show_timezone" => true}},
      {"Clock", ClockWidget, "digital", %{"timezone" => "UTC+2", "label" => "Stored offset"}},
      {"Clock", ClockWidget, "normal",
       %{"timezone" => "Asia/Tokyo", "seconds" => "always", "show_date" => false}},
      {"Clock", ClockWidget, "analog", %{"timezone" => "local"}},
      {"Clock", ClockWidget, "analog",
       %{"timezone" => "Asia/Tokyo", "show_timezone" => true, "numbers" => true}},
      {"World clock", WorldClockWidget, "normal", world},
      {"World clock", WorldClockWidget, "digital",
       Map.merge(world, %{
         "label" => "Offices",
         "city_5" => "Australia/Sydney",
         "city_6" => "America/Los_Angeles",
         "format" => "12h"
       })},
      {"World clock", WorldClockWidget, "analog", world},
      {"Countdown", CountdownWidget, "normal",
       %{"label" => "Launch", "timezone" => "UTC", "target" => wall.((3 * 24 + 4) * 3600)}},
      {"Countdown", CountdownWidget, "digital",
       %{"timezone" => "Europe/Tallinn", "target" => wall.(5 * 3600)}},
      {"Countdown", CountdownWidget, "normal",
       %{"label" => "Incident", "timezone" => "UTC", "target" => wall.(-(2 * 3600 + 600))}},
      {"Countdown", CountdownWidget, "normal",
       %{
         "label" => "Sale",
         "timezone" => "UTC",
         "target" => wall.(-60),
         "after" => "message",
         "message" => "The sale is on!"
       }},
      {"Countdown", CountdownWidget, "normal", %{}}
    ]
  end

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns[:phoenix_kit_current_scope]

    if Helpers.can_manage_shared?(scope) do
      {:ok,
       assign(socket,
         page_title: gettext("Widget kit"),
         boxes: @boxes,
         samples: samples(),
         five_minutes_ago: DateTime.add(DateTime.utc_now(), -300),
         theme: "light"
       )}
    else
      {:ok,
       socket
       |> put_flash(:error, gettext("You don't have permission to open the widget kit."))
       |> push_navigate(to: PhoenixKitDashboards.Paths.index())}
    end
  end

  @impl true
  def handle_event("theme", %{"theme" => theme}, socket) when theme in ["light", "dark"],
    do: {:noreply, assign(socket, :theme, theme)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-6 px-4 py-6">
      <.kit_styles />
      <div class="flex flex-wrap items-center justify-between gap-3">
        <p class="max-w-2xl text-sm text-base-content/70">
          {gettext(
            "Every widget component and every widget made from them, at fixed box sizes. A widget is done when it reads well in every box, in both themes."
          )}
        </p>
        <div class="join">
          <button
            :for={t <- ["light", "dark"]}
            type="button"
            phx-click="theme"
            phx-value-theme={t}
            class={["btn btn-sm join-item", @theme == t && "btn-primary"]}
          >
            {if t == "light", do: gettext("Light"), else: gettext("Dark")}
          </button>
        </div>
      </div>

      <div
        id="pk-kit"
        data-theme={if @theme == "dark", do: "phoenix-dark", else: "phoenix-light"}
        class="flex flex-col gap-8 rounded-box bg-base-200 p-5 text-base-content"
      >
        <section
          :for={{{title, module, view, settings}, i} <- Enum.with_index(@samples)}
          class="flex flex-col gap-2"
        >
          <h2 class="text-sm font-semibold">
            {title} · {view}<span class="font-normal text-base-content/60">{sample_note(settings)}</span>
          </h2>
          <div class="flex flex-wrap items-start gap-3">
            <div :for={{name, w, h} <- @boxes} class="flex flex-col gap-1">
              <div
                class="overflow-hidden rounded-lg border border-base-300 bg-base-100 shadow-sm"
                style={"width: #{w}px; height: #{h}px"}
              >
                <.live_component
                  module={module}
                  id={"kit-#{i}-#{name}"}
                  view={view}
                  settings={settings}
                  size={%{w: 12, h: 8}}
                  scope={nil}
                  context={%{}}
                />
              </div>
              <span class="font-mono text-[11px] text-base-content/50">{name} · {w}×{h}</span>
            </div>
          </div>
        </section>

        <section class="flex flex-col gap-2">
          <h2 class="text-sm font-semibold">live_time</h2>
          <div class="grid max-w-2xl grid-cols-[auto_1fr] gap-x-6 gap-y-1 rounded-lg bg-base-100 p-3 text-sm">
            <span class="font-mono text-xs text-base-content/60">:time Tokyo</span>
            <.live_time id="kit-lt-time" format={:time} zone="Asia/Tokyo" />
            <span class="font-mono text-xs text-base-content/60">:date_long</span>
            <.live_time id="kit-lt-dl" format={:date_long} />
            <span class="font-mono text-xs text-base-content/60">:offset Tallinn</span>
            <.live_time id="kit-lt-off" format={:offset} zone="Europe/Tallinn" />
            <span class="font-mono text-xs text-base-content/60">:day_rel Tokyo</span>
            <.live_time id="kit-lt-day" format={:day_rel} zone="Asia/Tokyo" />
            <span class="font-mono text-xs text-base-content/60">:offset_diff Tokyo</span>
            <.live_time id="kit-lt-diff" format={:offset_diff} zone="Asia/Tokyo" />
            <span class="font-mono text-xs text-base-content/60">:relative −5 min</span>
            <.live_time id="kit-lt-rel" format={:relative} at={@five_minutes_ago} />
            <span class="font-mono text-xs text-base-content/60">:countdown −5 min</span>
            <.live_time id="kit-lt-cd" format={:countdown} at={@five_minutes_ago} />
            <span class="font-mono text-xs text-base-content/60">:datetime −5 min</span>
            <.live_time id="kit-lt-dt" format={:datetime} at={@five_minutes_ago} />
          </div>
        </section>

        <section class="flex flex-col gap-2">
          <h2 class="text-sm font-semibold">{gettext("Frame states")}</h2>
          <div class="flex flex-wrap gap-3">
            <div
              :for={state <- [:ok, :loading, :empty, :denied, :error]}
              class="overflow-hidden rounded-lg border border-base-300 bg-base-100 shadow-sm"
              style="width: 240px; height: 130px"
            >
              <.frame id={"kit-frame-#{state}"} label={gettext("Orders")} icon="hero-inbox" state={state}>
                <div class="px-3 text-sm text-base-content/70">{gettext("The widget's own body.")}</div>
                <:footer href="#">{gettext("All 14 →")}</:footer>
              </.frame>
            </div>
          </div>
        </section>
      </div>
    </div>
    """
  end

  defp sample_note(settings) do
    settings
    |> Map.take(["timezone", "format", "seconds", "after", "numbers"])
    |> Enum.map_join("", fn {_k, v} -> " · #{v}" end)
  end
end
