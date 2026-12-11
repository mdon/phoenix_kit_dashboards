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

  @clocks [
    {"normal", %{"timezone" => "local"}},
    {"normal", %{"timezone" => "Europe/Tallinn", "show_timezone" => true}},
    {"digital", %{"timezone" => "America/New_York", "format" => "12h", "show_timezone" => true}},
    {"digital", %{"timezone" => "UTC+2", "label" => "Stored offset"}},
    {"analog", %{"timezone" => "local"}},
    {"analog", %{"timezone" => "Asia/Tokyo", "show_timezone" => true}}
  ]

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns[:phoenix_kit_current_scope]

    if Helpers.can_manage_shared?(scope) do
      {:ok,
       assign(socket,
         page_title: gettext("Widget kit"),
         boxes: @boxes,
         clocks: @clocks,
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
        <section :for={{{view, settings}, i} <- Enum.with_index(@clocks)} class="flex flex-col gap-2">
          <h2 class="text-sm font-semibold">
            {gettext("Clock")} · {view} · {settings["timezone"]}{if settings["format"],
              do: " · " <> settings["format"]}
          </h2>
          <div class="flex flex-wrap items-start gap-3">
            <div :for={{name, w, h} <- @boxes} class="flex flex-col gap-1">
              <div
                class="overflow-hidden rounded-lg border border-base-300 bg-base-100 shadow-sm"
                style={"width: #{w}px; height: #{h}px"}
              >
                <.live_component
                  module={ClockWidget}
                  id={"kit-clock-#{i}-#{name}"}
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
end
