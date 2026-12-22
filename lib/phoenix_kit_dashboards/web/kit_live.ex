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
  import PhoenixKitDashboards.Charts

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

        <section :for={{title, kind, data} <- chart_samples()} class="flex flex-col gap-2">
          <h2 class="text-sm font-semibold">{title}</h2>
          <div class="flex flex-wrap items-start gap-3">
            <div :for={{name, w, h} <- @boxes} class="flex flex-col gap-1">
              <div
                class="overflow-hidden rounded-lg border border-base-300 bg-base-100 shadow-sm"
                style={"width: #{w}px; height: #{h}px"}
              >
                <.frame id={"kit-chart-#{kind}-#{title}-#{name}"} label={data[:frame]}>
                  <.chart_sample kind={kind} data={data} />
                </.frame>
              </div>
              <span class="font-mono text-[11px] text-base-content/50">{name} · {w}×{h}</span>
            </div>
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

  # {title, kind, data} — every chart component, on made-up numbers.
  defp chart_samples do
    months = ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)
    intake = [38, 41, 45, 34, 28, 17, 30, 42, 60, 47, 29, 31]
    done = [30, 35, 40, 43, 31, 22, 19, 33, 41, 52, 48, 35]

    weeks =
      for {l, a, b, tone} <- [
            {"Overdue", 14, 1, :bad},
            {"W52", 3, 0, nil},
            {"W1", 16, 2, nil},
            {"W2", 13, 2, nil},
            {"W3", 9, 4, nil},
            {"W4", 12, 0, nil},
            {"W5", 4, 2, nil}
          ] do
        %{
          key: l,
          label: l,
          tone: tone,
          display: to_string(a + b),
          segments: [
            %{value: a, color: "success", label: "In progress"},
            %{value: b, color: "secondary", label: "Eeltellimus tootmine"}
          ]
        }
      end

    [
      {"stat · rising, up is good", :stat,
       %{
         label: "Handed over",
         value: "48",
         delta: 19,
         better: :up,
         delta_text: "19 more than last month",
         trend: [22, 31, 29, 35, 30, 41, 38, 48]
       }},
      {"stat · rising, up is bad", :stat,
       %{
         label: "Overdue handovers",
         value: "15",
         delta: 3,
         better: :down,
         delta_text: "3 more than last month",
         tone: :bad
       }},
      {"stat · neutral, money", :stat,
       %{
         label: "In production",
         value: "€1,594,547",
         short: "€1.6M",
         delta: -4,
         better: :none,
         delta_text: "4 fewer than last month"
       }},
      {"stat · no comparison yet", :stat,
       %{label: "New orders", value: "17", note: "Comparison from 18 Jan"}},
      {"bars", :bars,
       %{
         frame: "Pipeline",
         items:
           Enum.zip(
             [
               {"Proposal", 9, "neutral"},
               {"Pre-order", 14, "neutral"},
               {"Tellimus", 20, "secondary"},
               {"Measurement", 20, "info"},
               {"Eeltellimus tootmine", 22, "secondary"},
               {"In progress", 82, "success"}
             ],
             1..6
           )
           |> Enum.map(fn {{l, v, c}, i} ->
             %{key: i, label: l, value: v, display: to_string(v), color: c}
           end)
       }},
      {"bars · segmented", :bars,
       %{
         frame: "Designers",
         legend: [{"In production", "success"}, {"Earlier", "neutral"}],
         items:
           for {l, a, b} <- [
                 {"Liis Kask", 29, 12},
                 {"Kadri Tamm", 23, 17},
                 {"Andres Mets", 18, 15},
                 {"Triin Lepp", 17, 11},
                 {"Mihkel Saar", 17, 8}
               ] do
             %{
               key: l,
               label: l,
               value: a + b,
               display: to_string(a + b),
               segments: [
                 %{value: a, color: "success", label: "In production"},
                 %{value: b, color: "neutral", label: "Earlier"}
               ]
             }
           end
       }},
      {"columns · stacked", :columns,
       %{
         frame: "Handovers ahead",
         legend: [{"In progress", "success"}, {"Eeltellimus tootmine", "secondary"}],
         items: weeks
       }},
      {"columns · 12 months", :columns,
       %{
         frame: "Invoiced per month",
         items:
           for {{m, v}, i} <-
                 Enum.with_index(
                   Enum.zip(months, [465, 387, 531, 612, 631, 509, 413, 333, 312, 513, 575, 473])
                 ) do
             %{
               key: m,
               label: m,
               minor: rem(i, 3) != 0,
               display: "€#{v}k",
               segments: [%{value: v, color: "primary"}]
             }
           end
       }},
      {"line · two series", :line,
       %{
         frame: "New and handed over",
         x:
           months
           |> Enum.with_index()
           |> Enum.map(fn {m, i} -> %{label: m, minor: rem(i, 3) != 0} end),
         series: [
           %{label: "New", color: "primary", values: intake, display: "31"},
           %{label: "Handed over", color: "success", values: done, display: "35"}
         ]
       }},
      {"rows", :rows,
       %{
         frame: "Handovers at risk",
         items:
           for {n, who, b, val, tone} <- [
                 {"2026-0371-1", "Mari Kuusk · Kitchen", {"Measurement", "badge-info"},
                  "due in 3 days", :bad},
                 {"2026-0485-2", "Kodu Ehitus OÜ · Hallway", {"Tellimus", "badge-secondary"},
                  "due in 6 days", :warn},
                 {"2026-0553-1", "Jaan Rebane · Bathroom", {"Pre-order", "badge-ghost"},
                  "due in 9 days", :warn},
                 {"2026-0555-1", "Kati Ilves · Office", {"Tellimus", "badge-secondary"},
                  "due in 12 days", nil},
                 {"2026-0560-3", "Peeter Pärn · Furniture", {"Measurement", "badge-info"},
                  "due in 13 days", nil}
               ] do
             %{key: n, title: n, detail: who, badge: b, display: val, tone: tone}
           end
       }},
      {"progress · toward a target", :progress,
       %{
         frame: "Invoiced this month",
         label: "Invoiced this month",
         value: 605,
         max: 800,
         target: 700,
         display: "€605k",
         max_display: "of €700k",
         target_display: "Target €700k",
         note: "22 days in"
       }},
      {"progress · over", :progress,
       %{
         frame: "Workshop capacity",
         label: "Booked this week",
         value: 46,
         max: 40,
         display: "46",
         max_display: "of 40 slots",
         color: "warning",
         tone: :bad
       }},
      {"line · gaps, below zero, a target", :line,
       %{
         frame: "Margin per month",
         target: 40,
         target_label: "Target",
         format: &"#{&1}k",
         x:
           months
           |> Enum.with_index()
           |> Enum.map(fn {m, i} -> %{label: m, minor: rem(i, 3) != 0} end),
         series: [
           %{
             label: "Margin",
             color: "primary",
             values: [32, 41, 18, -12, nil, 26, 38, 44, 51, -6, 22, 35],
             display: "35k"
           }
         ]
       }}
    ]
  end

  attr(:kind, :atom, required: true)
  attr(:data, :map, required: true)

  defp chart_sample(%{kind: :stat} = assigns), do: ~H"<.stat {Map.drop(@data, [:frame])} />"

  defp chart_sample(%{kind: :bars} = assigns),
    do: ~H"<.bars items={@data.items} legend={@data[:legend] || []} />"

  defp chart_sample(%{kind: :columns} = assigns),
    do: ~H"<.columns items={@data.items} legend={@data[:legend] || []} />"

  defp chart_sample(%{kind: :line} = assigns),
    do: ~H"""
    <.line
      series={@data.series}
      x={@data.x}
      format={@data[:format]}
      target={@data[:target]}
      target_label={@data[:target_label]}
    />
    """

  defp chart_sample(%{kind: :progress} = assigns),
    do: ~H"<.progress {Map.drop(@data, [:frame])} />"

  defp chart_sample(%{kind: :rows} = assigns), do: ~H"<.rows items={@data.items} />"

  defp sample_note(settings) do
    settings
    |> Map.take(["timezone", "format", "seconds", "after", "numbers"])
    |> Enum.map_join("", fn {_k, v} -> " · #{v}" end)
  end
end
