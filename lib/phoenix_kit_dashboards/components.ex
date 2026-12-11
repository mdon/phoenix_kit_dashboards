defmodule PhoenixKitDashboards.Components do
  @moduledoc """
  Shared building blocks for widgets (the boss, 2026-12-11: widgets are made
  from components refined once and reused by every widget, instead of each
  widget inventing its own card, sizing and states). They live here, in the
  dashboards module, until something outside dashboards needs them.

  A widget author writes the data and picks components:

      import PhoenixKitDashboards.Components

      <.frame id={@id} label="Orders" state={:ok}>
        …the widget's body…
        <:footer href={…}>All 14 →</:footer>
      </.frame>

  ## What is here

    * `frame/1` — the card: an optional label row, the body, an optional
      footer link, and the standard `:loading` / `:empty` / `:denied` /
      `:error` states. Its body is a **size container named `pkw`**: what a
      widget shows can follow the box's real size with
      `@container pkw (min-width: …) and (min-height: …)` rules (the board's
      columns change width with the screen, so the server cannot know it).
    * `live_time/1` — a time the browser keeps current (`DashboardLiveTime`
      hook): the time of day, a short or long date, or the zone's offset, in
      any IANA zone or the viewer's own, in the viewer's language. The server
      renders a snapshot for the first paint and for pages without
      JavaScript; there is no server tick.
    * `kit_styles/1` — the CSS the components (and the built-in widgets that
      use them) need, rendered once per board with the page's nonce.

  The look is the board's: daisyUI theme colours (light and dark), the page's
  sans with tabular figures for anything that counts.
  """

  use Phoenix.Component
  use Gettext, backend: PhoenixKitDashboards.Gettext

  import PhoenixKitWeb.Components.Core.Icon

  alias PhoenixKitDashboards.Zones

  # ── frame ─────────────────────────────────────────────────────────────

  @doc """
  The widget card.

  `state` is `:ok` (the body), or `:loading`, `:empty`, `:denied`, `:error`
  (a standard placeholder in place of the body, worded by `state_message`
  when given). `label` nil or "" leaves out the label row.
  """
  attr(:id, :string, required: true)
  attr(:label, :string, default: nil)
  attr(:icon, :string, default: nil)
  attr(:state, :atom, default: :ok, values: [:ok, :loading, :empty, :denied, :error])
  attr(:state_message, :string, default: nil)
  attr(:class, :any, default: nil)
  attr(:body_class, :any, default: nil)
  slot(:inner_block)
  slot(:actions, doc: "small controls at the end of the label row")

  slot :footer, doc: "one link at the foot of the card" do
    attr(:href, :string)
  end

  def frame(assigns) do
    ~H"""
    <div id={@id} class={["pk-wf flex h-full min-h-0 flex-col", @class]}>
      <div
        :if={@label not in [nil, ""] or @actions != []}
        class="pk-wf-head flex shrink-0 items-center justify-between gap-2 px-3 pt-2.5"
      >
        <span class="flex min-w-0 items-center gap-1.5 text-sm font-medium text-base-content/70">
          <.icon :if={@icon} name={@icon} class="size-4 shrink-0 opacity-70" />
          <span class="truncate">{@label}</span>
        </span>
        {render_slot(@actions)}
      </div>
      <div class={["pk-wf-body relative min-h-0 flex-1", @body_class]}>
        <%= if @state == :ok do %>
          {render_slot(@inner_block)}
        <% else %>
          <.frame_state state={@state} message={@state_message} />
        <% end %>
      </div>
      <div :for={foot <- @footer} class="pk-wf-foot shrink-0 px-3 pb-2.5">
        <.link
          :if={foot[:href]}
          navigate={foot[:href]}
          class="text-xs text-base-content/60 hover:underline"
        >
          {render_slot(foot)}
        </.link>
        <span :if={!foot[:href]} class="text-xs text-base-content/60">{render_slot(foot)}</span>
      </div>
    </div>
    """
  end

  attr(:state, :atom, required: true)
  attr(:message, :string, default: nil)

  defp frame_state(assigns) do
    ~H"""
    <div class="flex h-full flex-col items-center justify-center gap-1 px-3 text-center text-sm text-base-content/55">
      <span :if={@state == :loading} class="loading loading-dots loading-sm" aria-hidden="true"></span>
      <.icon :if={@state == :denied} name="hero-lock-closed" class="size-5 opacity-60" />
      <.icon :if={@state == :error} name="hero-exclamation-triangle" class="size-5 text-warning" />
      <span>{@message || default_state_message(@state)}</span>
    </div>
    """
  end

  defp default_state_message(:loading), do: gettext("Loading…")
  defp default_state_message(:empty), do: gettext("Nothing to show yet.")
  defp default_state_message(:denied), do: gettext("You don't have access to this.")
  defp default_state_message(:error), do: gettext("This couldn't be loaded.")

  # ── live_time ─────────────────────────────────────────────────────────

  @doc """
  A time the browser keeps current, in one `format`:

    * `:time` — hours and minutes, with the seconds in their own element
      (`.pk-lt-sec`, so a widget can show them only where they fit) and the
      day period (`.pk-lt-period`, AM/PM) in another;
    * `:date_short` — "11 Dec"; `:date_long` — "Thursday, 11 December";
    * `:offset` — the zone's current offset, "GMT+2" (DST-aware).

  `zone` is a stored zone value (`"local"`, `"UTC"`, an IANA name, a fixed
  offset — see `PhoenixKitDashboards.Zones`); `hour_cycle` is `"auto"` (the
  viewer's language decides), `"24h"` or `"12h"`.

  The element's own text is the browser's (`phx-update="ignore"`): a
  LiveView re-render does not write the server's snapshot back over the
  ticking time. Settings travel in `data-*` attributes on the hook root,
  which a re-render does update.
  """
  attr(:id, :string, required: true)
  attr(:format, :atom, required: true, values: [:time, :date_short, :date_long, :offset])
  attr(:zone, :any, default: "local")
  attr(:hour_cycle, :string, default: "auto")
  attr(:class, :any, default: nil)

  def live_time(assigns) do
    zone = Zones.resolve(assigns.zone)
    snap = snapshot(zone)

    assigns =
      assign(assigns,
        resolved: zone,
        snap: snap,
        locale: Gettext.get_locale(PhoenixKitDashboards.Gettext)
      )

    ~H"""
    <span
      id={@id}
      phx-hook="DashboardLiveTime"
      class={["pk-lt", @class]}
      data-format={@format}
      data-zone={zone_attr(@resolved)}
      data-offset={offset_attr(@resolved)}
      data-hour-cycle={@hour_cycle}
      data-locale={@locale}
    ><time id={@id <> "-t"} datetime={DateTime.to_iso8601(@snap.utc)} phx-update="ignore">{snapshot_text(
          @format,
          @snap,
          @hour_cycle
        )}</time></span>
    """
  end

  # The server's best guess at the zone's wall time for the first paint: an
  # IANA zone needs a time zone database the host may not have, and the
  # viewer's own zone is unknown here — both fall back to UTC (labelled so),
  # which the browser corrects on connect.
  @doc false
  def snapshot(zone) do
    utc = DateTime.utc_now()

    {wall, label} =
      case zone do
        {:offset, m} -> {DateTime.add(utc, m * 60, :second), offset_label(m)}
        {:iana, "UTC"} -> {utc, "UTC"}
        {:iana, name} -> shifted(utc, name)
        :local -> {utc, "UTC"}
      end

    %{utc: utc, wall: wall, label: label}
  end

  defp shifted(utc, name) do
    case DateTime.shift_zone(utc, name) do
      {:ok, wall} -> {wall, offset_label(div(wall.utc_offset + wall.std_offset, 60))}
      {:error, _} -> {utc, "UTC"}
    end
  rescue
    _ -> {utc, "UTC"}
  end

  @doc false
  def offset_label(0), do: "GMT"

  def offset_label(minutes) do
    sign = if minutes < 0, do: "-", else: "+"
    abs = abs(minutes)
    h = div(abs, 60)
    m = rem(abs, 60)
    "GMT#{sign}#{h}" <> if(m > 0, do: ":#{String.pad_leading("#{m}", 2, "0")}", else: "")
  end

  defp zone_attr(:local), do: "local"
  defp zone_attr({:iana, name}), do: name
  defp zone_attr({:offset, _m}), do: "offset"

  defp offset_attr({:offset, m}), do: m
  defp offset_attr(_zone), do: nil

  # The snapshot's text, shaped like the hook's so the swap is invisible.
  defp snapshot_text(:time, %{wall: w}, cycle) do
    {hh, period} = hour(w.hour, cycle)
    assigns = %{hm: "#{hh}:#{pad(w.minute)}", sec: ":#{pad(w.second)}", period: period}

    ~H"""
    <span class="pk-lt-hm">{@hm}</span><span class="pk-lt-sec">{@sec}</span><span
      :if={@period}
      class="pk-lt-period"
    > {@period}</span>
    """
  end

  defp snapshot_text(:date_short, %{wall: w}, _cycle), do: Calendar.strftime(w, "%-d %b")
  defp snapshot_text(:date_long, %{wall: w}, _cycle), do: Calendar.strftime(w, "%A, %-d %B")
  defp snapshot_text(:offset, %{label: label}, _cycle), do: label

  defp hour(h, "12h"), do: {pad(rem(h + 11, 12) + 1), if(h < 12, do: "AM", else: "PM")}
  defp hour(h, _cycle), do: {pad(h), nil}

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")

  # ── shared CSS ────────────────────────────────────────────────────────

  @doc """
  The components' CSS, once per board (two boards on a page render it twice,
  which is harmless). Container queries need real CSS, which Tailwind's
  utilities cannot express for heights; the rules are static, so the page's
  nonce is all a strict policy needs.
  """
  def kit_styles(assigns) do
    ~H"""
    <style nonce={PhoenixKitDashboards.Web.CSP.nonce(:style)}>
      .pk-wf-body { container: pkw / size; }
      .pk-lt { font-variant-numeric: tabular-nums lining-nums; white-space: nowrap; }
      .pk-lt-period { font-size: .42em; font-weight: 500; letter-spacing: .03em; opacity: .65; }

      /* ── Clock ─────────────────────────────────────────────────────────
         Every detail is rendered; the body's real size reveals it.
         --pk-hs / --pk-ws: the share of the body's height / width the time
         may take, narrowed as the label, seconds and dates claim room. */
      .pk-clock {
        --pk-hs: 64; --pk-ws: 30; --pk-face-room: 10px;
        height: 100%; display: flex; flex-direction: column; align-items: center;
        justify-content: center; gap: .3rem; padding: 6px 12px; text-align: center;
        line-height: 1; color: var(--color-base-content);
      }
      .pk-clock-label, .pk-clock-meta { color: color-mix(in oklab, var(--color-base-content) 72%, transparent); }
      .pk-clock-label {
        display: none; max-width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;
        font-size: clamp(.75rem, 7cqh, 1rem); font-weight: 500; letter-spacing: .01em;
      }
      .pk-clock-text { display: flex; flex-direction: column; align-items: center; gap: .3rem; min-width: 0; max-width: 100%; }
      .pk-clock-digits {
        font-weight: 600; letter-spacing: -.015em;
        font-size: clamp(.95rem, min(calc(var(--pk-hs) * 1cqh), calc(var(--pk-ws) * 1cqw)), 7.5rem);
      }
      .pk-clock--digital .pk-clock-digits {
        font-family: ui-monospace, "SF Mono", SFMono-Regular, Menlo, Consolas, monospace;
        font-weight: 500; letter-spacing: 0;
      }
      .pk-clock .pk-lt-sec { display: none; }
      .pk-clock .pk-lt-sec { color: color-mix(in oklab, currentColor 55%, transparent); }
      .pk-clock-meta { display: flex; flex-direction: column; align-items: center; gap: .3rem; font-size: clamp(.75rem, 8cqh, 1.15rem); }
      .pk-clock-date-short, .pk-clock-date-long, .pk-clock-zone { display: none; }
      .pk-clock-meta > * { max-width: 100%; overflow: hidden; text-overflow: ellipsis; }
      .pk-clock-zone { font-size: .85em; letter-spacing: .03em; }
      .pk-clock:has(.pk-lt-period) { --pk-ws: 24; }

      /* The label, from a box that has room for it. */
      @container pkw (min-height: 72px) and (min-width: 150px) {
        .pk-clock-label { display: block; }
        .pk-clock--labelled { --pk-hs: 50; --pk-face-room: 34px; }
      }
      /* Seconds, from a box wide enough for eight digits. */
      @container pkw (min-width: 190px) and (min-height: 56px) {
        .pk-clock .pk-lt-sec { display: inline; }
        .pk-clock { --pk-ws: 19; }
        .pk-clock:has(.pk-lt-period) { --pk-ws: 16; }
      }
      /* A short date, then the long one with the weekday. */
      @container pkw (min-height: 104px) and (min-width: 140px) {
        .pk-clock-date-short, .pk-clock-zone { display: block; }
        .pk-clock { --pk-hs: 44; --pk-face-room: 40px; }
        .pk-clock--labelled { --pk-hs: 36; --pk-face-room: 64px; }
      }
      @container pkw (min-height: 150px) and (min-width: 250px) {
        .pk-clock-date-short { display: none; }
        .pk-clock-date-long { display: block; }
      }

      /* ── Analog ─────────────────────────────────────────────────────── */
      /* The text column dissolves so the label sits above the dial and the
         date below it; on a wide box it becomes a column beside the dial. */
      .pk-clock--analog .pk-clock-text { display: contents; }
      .pk-clock--analog .pk-clock-label { order: -1; }
      .pk-clock--analog .pk-clock-digits { display: none; }
      .pk-clock-face {
        position: relative; flex: none; aspect-ratio: 1; border-radius: 9999px;
        width: min(calc(100cqw - 24px), calc(100cqh - var(--pk-face-room)), 34rem);
        /* The ticks turn about the centre in full-size boxes; keep those boxes in. */
        overflow: hidden;
        background: color-mix(in oklab, var(--color-base-content) 4%, transparent);
        box-shadow: inset 0 0 0 1px color-mix(in oklab, var(--color-base-content) 14%, transparent);
        color: var(--color-base-content);
      }
      .pk-tick { position: absolute; inset: 0; pointer-events: none; }
      .pk-tick::before {
        content: ""; position: absolute; left: 50%; top: 4%; width: 1px; height: 3%;
        transform: translateX(-50%); border-radius: 1px; display: none;
        background: color-mix(in oklab, currentColor 30%, transparent);
      }
      .pk-tick--major::before { display: block; width: 2px; height: 6.5%; background: color-mix(in oklab, currentColor 50%, transparent); }
      .pk-tick--card::before { width: 3px; height: 9%; background: color-mix(in oklab, currentColor 75%, transparent); }
      .pk-hand {
        position: absolute; left: 50%; bottom: 50%; border-radius: 9999px; transform-origin: 50% 100%;
        transform: translateX(-50%); animation: pk-spin linear infinite; background: currentColor;
      }
      .pk-hand--h { width: 3.6%; height: 26%; animation-duration: 43200s; animation-delay: calc(var(--pk-h) * -1s); }
      .pk-hand--m { width: 2.4%; height: 38%; animation-duration: 3600s; animation-delay: calc(var(--pk-m) * -1s); }
      .pk-hand--s {
        display: none; width: max(1px, .9%); height: 44%; animation-duration: 60s; animation-delay: calc(var(--pk-s) * -1s);
        background: var(--color-primary);
      }
      .pk-face-hub {
        position: absolute; left: 50%; top: 50%; width: 5%; aspect-ratio: 1; border-radius: 9999px;
        transform: translate(-50%, -50%); background: currentColor;
      }
      @keyframes pk-spin { from { transform: translateX(-50%) rotate(0deg); } to { transform: translateX(-50%) rotate(360deg); } }

      /* The second hand and the minute marks only where they read. */
      @container pkw (min-width: 150px) and (min-height: 150px) {
        .pk-hand--s { display: block; }
      }
      @container pkw (min-width: 240px) and (min-height: 240px) {
        .pk-tick:not(.pk-tick--major)::before { display: block; }
      }
      /* A wide, low box: the dial with the digital time beside it. */
      @container pkw (min-width: 360px) and (min-aspect-ratio: 8 / 5) {
        .pk-clock--analog { flex-direction: row; gap: 1.75rem; }
        .pk-clock--analog .pk-clock-face { width: min(46cqw, calc(100cqh - 16px), 34rem); }
        .pk-clock--analog .pk-clock-text {
          display: flex; align-items: flex-start; text-align: left; flex: 1 1 auto; min-width: 0; overflow: hidden;
        }
        /* Beside a dial the column is narrow: the short date, until it is not. */
        .pk-clock--analog .pk-clock-date-long { display: none; }
        .pk-clock--analog .pk-clock-date-short { display: block; }
        .pk-clock--analog .pk-clock-meta { align-items: flex-start; }
        /* The text column gets what the dial leaves (about half the width). */
        .pk-clock--analog .pk-clock-digits { display: block; --pk-hs: 28; --pk-ws: 8; }
        .pk-clock--analog:has(.pk-lt-period) .pk-clock-digits { --pk-ws: 6.6; }
      }

      /* Too small for a dial (under 72px across once padded, or 72px high):
         the digital time stands in, at the digital view's own size. After the
         wide rule, so a long low box gets full-size digits, not the beside-a-
         dial ones. */
      @container pkw (max-width: 95px), (max-height: 71px) {
        .pk-clock--analog { flex-direction: column; }
        .pk-clock--analog .pk-clock-face { display: none; }
        .pk-clock--analog .pk-clock-text { align-items: center; text-align: center; }
        .pk-clock--analog .pk-clock-meta { display: none; }
        /* The tier's own sizes, as the digital view gets them. */
        .pk-clock--analog .pk-clock-digits,
        .pk-clock--analog:has(.pk-lt-period) .pk-clock-digits { display: block; --pk-hs: inherit; --pk-ws: inherit; }
      }

      @container pkw (min-width: 600px) and (min-aspect-ratio: 8 / 5) {
        .pk-clock--analog .pk-clock-date-long { display: block; }
        .pk-clock--analog .pk-clock-date-short { display: none; }
      }

      /* A narrow, tall box: the seconds would squeeze the time into a small
         line in a mostly empty card. Hours and minutes, large, instead. */
      @container pkw (max-width: 259px) and (max-aspect-ratio: 4 / 5) {
        .pk-clock .pk-lt-sec { display: none; }
        .pk-clock { --pk-ws: 30; }
        .pk-clock:has(.pk-lt-period) { --pk-ws: 24; }
      }

      @media (prefers-reduced-motion: reduce) {
        .pk-hand { animation-play-state: paused; }
        .pk-hand--s { display: none !important; }
      }
    </style>
    """
  end
end
