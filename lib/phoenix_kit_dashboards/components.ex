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
      hook): the time of day, a date, the zone's offset or its lead over the
      viewer, a countdown to an instant or "5 minutes ago", in any IANA zone
      or the viewer's own, in the viewer's language. The server
      renders a snapshot for the first paint and for pages without
      JavaScript; there is no server tick.
    * `dial/1` — an analog dial in any zone, its hands turned by CSS
      animation (no tick from anyone), optionally numbered.
    * Figures and charts (`stat/1`, `bars/1`, `columns/1`, `line/1`,
      `rows/1`) are in `PhoenixKitDashboards.Charts`; numbers in words in
      `PhoenixKitDashboards.Format`.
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
      <div :for={foot <- @footer} :if={@state == :ok} class="pk-wf-foot shrink-0 px-3 pb-2.5">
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

  @formats [
    :time,
    :date_short,
    :date_long,
    :offset,
    :datetime,
    :day_rel,
    :offset_diff,
    :countdown,
    :relative
  ]

  @doc """
  A time the browser keeps current, in one `format`:

    * `:time` — hours and minutes, with the seconds in their own element
      (`.pk-lt-sec`, so a widget can show them only where they fit) and the
      day period (`.pk-lt-period`, AM/PM) in another. The root carries
      `data-night` from 20:00 to 06:00 in the zone;
    * `:date_short` — "11 Dec"; `:date_long` — "Thursday, 11 December";
    * `:datetime` — "Thu 24 December at 18:00";
    * `:offset` — the zone's current offset, "GMT+2" (DST-aware);
    * `:day_rel` — the zone's day against the viewer's: "tomorrow",
      "yesterday", nothing when it is the same day;
    * `:offset_diff` — the zone's lead over the viewer: "+7h", nothing when
      none;
    * `:countdown` — the time to `at` (`.pk-lt-days` "12 days",
      `.pk-lt-dshort` "12d", `.pk-lt-hm`, `.pk-lt-sec`), counting up once
      past, when the root carries `data-past`;
    * `:relative` — `at` against now: "5 minutes ago", "in 2 hours".

  `zone` is a stored zone value (`"local"`, `"UTC"`, an IANA name, a fixed
  offset — see `PhoenixKitDashboards.Zones`); `hour_cycle` is `"auto"` (the
  viewer's language decides), `"24h"` or `"12h"`.

  A fixed instant instead of now: `at` (a `DateTime`), or `at_wall`, a wall
  time `"2026-12-24T18:00"` in `zone` (what a person types for "when"; the
  browser turns it into an instant with its zone database). The time and
  date formats then show that instant.

  The element's own text is the browser's (`phx-update="ignore"`): a
  LiveView re-render does not write the server's snapshot back over the
  ticking time. Settings travel in `data-*` attributes on the hook root,
  which a re-render does update.
  """
  attr(:id, :string, required: true)
  attr(:format, :atom, required: true, values: @formats)
  attr(:zone, :any, default: "local")
  attr(:hour_cycle, :string, default: "auto")
  attr(:at, :any, default: nil, doc: "a DateTime: show or count to this instant")
  attr(:at_wall, :string, default: nil, doc: ~s(a wall time "2026-12-24T18:00" in `zone`))
  attr(:class, :any, default: nil)

  def live_time(assigns) do
    zone = Zones.resolve(assigns.zone)
    now = DateTime.utc_now()
    target = instant(assigns.at, assigns.at_wall, zone)
    shown = if assigns.format in [:countdown, :relative], do: now, else: target || now
    # A wall time IS what the zone's clock shows then, whatever the server
    # knows about zones: paint it as given.
    wall = is_binary(assigns.at_wall) && parse_wall(assigns.at_wall)

    assigns =
      assign(assigns,
        resolved: zone,
        now: now,
        target: target,
        snap: paint(snapshot(zone, shown), wall, assigns.at),
        locale: Gettext.get_locale(PhoenixKitDashboards.Gettext),
        at_iso: match?(%DateTime{}, assigns.at) && DateTime.to_iso8601(assigns.at),
        past: target != nil and DateTime.compare(target, now) == :lt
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
      data-at={@at_iso || nil}
      data-at-wall={!@at_iso && @at_wall}
      data-past={@format == :countdown and @past}
    ><time id={@id <> "-t"} datetime={DateTime.to_iso8601(@snap.utc)} phx-update="ignore">{snapshot_text(
          @format,
          @snap,
          @hour_cycle,
          @now,
          @target
        )}</time></span>
    """
  end

  defp paint(snap, %NaiveDateTime{} = wall, nil), do: %{snap | wall: wall}
  defp paint(snap, _wall, _at), do: snap

  # `at` or `at_wall` as a UTC instant, when the server can tell: nil for the
  # viewer's own zone (unknown here) and for an IANA zone without a time zone
  # database. Then a countdown paints nothing and never claims "past" before
  # the browser, which knows, has placed it.
  @doc false
  def instant(%DateTime{} = at, _wall, _zone), do: at

  def instant(_at, wall, zone) when is_binary(wall) do
    case parse_wall(wall) do
      nil -> nil
      naive -> wall_to_utc(naive, zone)
    end
  end

  def instant(_at, _wall, _zone), do: nil

  @doc false
  def parse_wall(wall) when not is_binary(wall), do: nil

  def parse_wall(wall) do
    with true <- Regex.match?(~r/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2})?$/, wall),
         {:ok, naive} <-
           NaiveDateTime.from_iso8601(
             if(String.length(wall) == 16, do: wall <> ":00", else: wall)
           ) do
      naive
    else
      _ -> nil
    end
  end

  defp wall_to_utc(naive, {:offset, m}),
    do: naive |> NaiveDateTime.add(-m * 60, :second) |> DateTime.from_naive!("Etc/UTC")

  defp wall_to_utc(naive, {:iana, "UTC"}), do: DateTime.from_naive!(naive, "Etc/UTC")

  defp wall_to_utc(naive, {:iana, name}) do
    case DateTime.from_naive(naive, name) do
      {:ok, dt} -> DateTime.shift_zone!(dt, "Etc/UTC")
      {:ambiguous, dt, _} -> DateTime.shift_zone!(dt, "Etc/UTC")
      {:gap, _, dt} -> DateTime.shift_zone!(dt, "Etc/UTC")
      _ -> nil
    end
  rescue
    _ -> nil
  end

  defp wall_to_utc(_naive, :local), do: nil

  # The server's best guess at the zone's wall time for the first paint: an
  # IANA zone needs a time zone database the host may not have, and the
  # viewer's own zone is unknown here — both fall back to UTC (labelled so),
  # which the browser corrects on connect.
  @doc false
  def snapshot(zone, utc \\ DateTime.utc_now()) do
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
  defp snapshot_text(:time, %{wall: w}, cycle, _now, _target) do
    {hh, period} = hour(w.hour, cycle)
    assigns = %{hm: "#{hh}:#{pad(w.minute)}", sec: ":#{pad(w.second)}", period: period}

    ~H"""
    <span class="pk-lt-hm">{@hm}</span><span class="pk-lt-sec">{@sec}</span><span
      :if={@period}
      class="pk-lt-period"
    > {@period}</span>
    """
  end

  defp snapshot_text(:countdown, _snap, _cycle, _now, nil), do: ""

  defp snapshot_text(:countdown, _snap, _cycle, now, target) do
    t = abs(DateTime.diff(target, now, :second))
    days = div(t, 86_400)

    assigns = %{
      long: if(days > 0, do: ngettext("%{count} day", "%{count} days", days) <> " ", else: ""),
      short: if(days > 0, do: "#{days}d ", else: ""),
      hm: "#{pad(div(rem(t, 86_400), 3600))}:#{pad(div(rem(t, 3600), 60))}",
      sec: ":#{pad(rem(t, 60))}"
    }

    ~H"""
    <span class="pk-lt-days">{@long}</span><span class="pk-lt-dshort">{@short}</span><span class="pk-lt-hm">{@hm}</span><span class="pk-lt-sec">{@sec}</span>
    """
  end

  defp snapshot_text(:relative, _snap, _cycle, _now, nil), do: ""
  defp snapshot_text(:relative, _snap, _cycle, _now, t), do: Calendar.strftime(t, "%-d %b %H:%M")
  defp snapshot_text(f, _snap, _cycle, _now, _target) when f in [:day_rel, :offset_diff], do: ""
  defp snapshot_text(:date_short, %{wall: w}, _c, _n, _t), do: Calendar.strftime(w, "%-d %b")
  defp snapshot_text(:date_long, %{wall: w}, _c, _n, _t), do: Calendar.strftime(w, "%A, %-d %B")

  defp snapshot_text(:datetime, %{wall: w}, _c, _n, _t),
    do: Calendar.strftime(w, "%a %-d %B, %H:%M")

  defp snapshot_text(:offset, %{label: label}, _c, _n, _t), do: label

  defp hour(h, "12h"), do: {pad(rem(h + 11, 12) + 1), if(h < 12, do: "AM", else: "PM")}
  defp hour(h, _cycle), do: {pad(h), nil}

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")

  # ── dial ──────────────────────────────────────────────────────────────

  @doc """
  An analog dial in `zone`. The hands turn by CSS animation from the phase
  the server writes (`--pk-h/m/s`: seconds into the half-day, hour, minute),
  so a re-render or a page without JavaScript still shows the right time and
  keeps moving; the `DashboardClockFace` hook re-phases them from the
  browser's clock in the zone on connect, on waking and at daylight-saving
  changes. `numbers` puts 1–12 on the dial. Sized by its container's CSS
  (`.pk-clock-face`); it is square and draws itself relative to its width.
  """
  attr(:id, :string, required: true)
  attr(:zone, :any, default: "local")
  attr(:numbers, :boolean, default: false)
  attr(:class, :any, default: nil)

  def dial(assigns) do
    zone = Zones.resolve(assigns.zone)
    w = snapshot(zone).wall
    s = w.second + elem(w.microsecond, 0) / 1_000_000

    assigns =
      assign(assigns,
        resolved: zone,
        phase:
          "--pk-h: #{Float.round(rem(w.hour, 12) * 3600 + w.minute * 60 + s, 3)}; " <>
            "--pk-m: #{Float.round(w.minute * 60 + s, 3)}; --pk-s: #{Float.round(s, 3)};",
        # {angle, hour mark, quarter mark, the minute either side of an hour}
        ticks: for(i <- 0..59, do: {i * 6, rem(i, 5) == 0, rem(i, 15) == 0}),
        numerals:
          for n <- 1..12 do
            rad = n * :math.pi() / 6

            {n, Float.round(50 + 41.5 * :math.sin(rad), 2),
             Float.round(50 - 41.5 * :math.cos(rad), 2)}
          end
      )

    ~H"""
    <div
      id={@id}
      class={["pk-clock-face", @numbers && "pk-clock-face--numbers", @class]}
      phx-hook="DashboardClockFace"
      data-zone={zone_attr(@resolved)}
      data-offset={offset_attr(@resolved)}
      style={@phase}
      aria-hidden="true"
    >
      <span
        :for={{deg, major, cardinal} <- @ticks}
        class={["pk-tick", major && "pk-tick--major", cardinal && "pk-tick--card"]}
        style={"transform: rotate(#{deg}deg)"}
      ></span>
      <span
        :for={{n, x, y} <- @numerals}
        :if={@numbers}
        class="pk-numeral"
        style={"left: #{x}%; top: #{y}%"}
      >{n}</span>
      <span class="pk-hand pk-hand--h"></span>
      <span class="pk-hand pk-hand--m"></span>
      <span class="pk-hand pk-hand--s"></span>
      <span class="pk-face-hub"></span>
    </div>
    """
  end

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
      /* A low card gives its whole height to the body: no label row. */
      .pk-wf { container: pkf / size; }
      @container pkf (max-height: 99px) { .pk-wf-head { display: none !important; } }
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
        /* The offset line under the date: one more line for the dial to leave. */
        .pk-clock:has(.pk-clock-zone) { --pk-face-room: 58px; }
        .pk-clock.pk-clock--labelled:has(.pk-clock-zone) { --pk-face-room: 84px; }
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
          display: flex; align-items: flex-start; text-align: left; flex: 0 1 auto; min-width: 0; overflow: hidden;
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

      /* The clock's own choices: seconds always / never, no date. Two
         classes, so they outrank every size tier. */
      .pk-clock.pk-clock--sec-always .pk-lt-sec { display: inline !important; }
      .pk-clock.pk-clock--sec-always { --pk-ws: 19; }
      .pk-clock.pk-clock--sec-always:has(.pk-lt-period) { --pk-ws: 16; }
      .pk-clock.pk-clock--sec-never .pk-lt-sec,
      .pk-clock.pk-clock--sec-never .pk-hand--s { display: none !important; }
      .pk-clock.pk-clock--sec-never { --pk-ws: 30; }
      .pk-clock.pk-clock--sec-never:has(.pk-lt-period) { --pk-ws: 24; }
      .pk-clock.pk-clock--no-date .pk-clock-date-short,
      .pk-clock.pk-clock--no-date .pk-clock-date-long { display: none !important; }

      /* Numbers on the dial: sized by the dial itself. */
      .pk-clock-face--numbers { container-type: inline-size; }
      .pk-numeral {
        position: absolute; transform: translate(-50%, -50%); line-height: 1;
        font-size: max(7px, 8.5cqi); font-weight: 500; font-variant-numeric: tabular-nums;
        color: color-mix(in oklab, var(--color-base-content) 80%, transparent);
      }
      /* Numbers replace the marks (Max, 2026-12-21: marks beside the
         numbers looked off), so they sit well in from the rim. */
      .pk-clock-face--numbers .pk-tick::before { display: none !important; }
      /* ...and the hands reach up to them (the numbers start about 37% out). */
      .pk-clock-face--numbers .pk-hand--h { height: 25%; }
      .pk-clock-face--numbers .pk-hand--m { height: 35%; }
      .pk-clock-face--numbers .pk-hand--s { height: 37%; }
      /* Too small a dial to read twelve numbers: the hour marks instead. */
      @container (max-width: 109px) {
        .pk-numeral { display: none; }
        .pk-clock-face--numbers .pk-tick--major::before { display: block !important; }
      }

      /* ── World clock ──────────────────────────────────────────────────
         A row per place (--pk-n of them share the height). */
      .pk-wc {
        height: 100%; display: flex; flex-direction: column; justify-content: safe center;
        padding: 2px 12px 4px; min-height: 0; overflow: hidden;
      }
      /* A row never shrinks below one readable line: the places that do not
         fit are cut off at the bottom, never drawn over each other. */
      .pk-wc-row {
        flex: 1 0 1.4rem; min-height: 1.4rem; display: flex; align-items: center; gap: .75rem;
        border-top: 1px solid color-mix(in oklab, var(--color-base-content) 8%, transparent);
      }
      .pk-wc-row:first-child { border-top: 0; }
      .pk-wc-name { flex: 1 1 auto; min-width: 0; display: flex; align-items: baseline; gap: .5rem; }
      .pk-wc-city {
        font-weight: 500; white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
        font-size: clamp(.75rem, calc(100cqh / var(--pk-n) * .28), 1.15rem);
      }
      .pk-wc-meta {
        display: none; align-items: baseline; gap: .4rem; white-space: nowrap; font-size: .75rem;
        color: color-mix(in oklab, var(--color-base-content) 72%, transparent);
      }
      .pk-wc-time {
        display: flex; align-items: center; gap: .3rem; white-space: nowrap; font-weight: 600; line-height: 1;
        font-size: clamp(.85rem, min(calc(100cqh / var(--pk-n) * .5), 9cqw), 2.6rem);
      }
      .pk-wc--digital .pk-wc-time { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-weight: 500; }
      .pk-wc .pk-lt-sec { display: none; color: color-mix(in oklab, var(--color-base-content) 55%, transparent); }
      .pk-wc-night { display: none; width: .7em; height: .7em; color: color-mix(in oklab, var(--color-base-content) 55%, transparent); }
      .pk-wc-row:has(.pk-lt[data-night]) .pk-wc-night { display: inline-block; }
      .pk-wc-meta .pk-lt:has(time:empty) { display: none; }
      @container pkw (min-width: 250px) { .pk-wc-meta { display: inline-flex; } }
      /* Narrow: the name over the time. */
      @container pkw (max-width: 139px) {
        .pk-wc-row { flex-direction: column; align-items: flex-start; justify-content: center; gap: 0; flex-basis: 2.3rem; }
        .pk-wc-city { font-size: .7rem; max-width: 100%; }
        .pk-wc-time { font-size: .85rem; }
        .pk-wc .pk-lt-period, .pk-wc-night { display: none !important; }
      }
      @container pkw (min-width: 440px) { .pk-wc .pk-lt-sec { display: inline; } }

      /* Analog: a dial per place, side by side; two per row in a tall box. */
      .pk-wc--analog { flex-direction: row; flex-wrap: wrap; align-content: center; gap: 10px 12px; padding: 8px 12px; }
      /* Top-aligned, so every dial sits on one line whatever its text adds. */
      .pk-wc--analog .pk-wc-row {
        flex: 1 1 0; min-width: 0; flex-direction: column; justify-content: flex-start; gap: 4px; border: 0;
      }
      .pk-wc--analog .pk-clock-face { width: min(100%, calc(100cqh - 76px), 16rem); }
      .pk-wc--analog .pk-tick:not(.pk-tick--major)::before { display: none !important; }
      .pk-wc--analog .pk-wc-name { flex: none; flex-direction: column; align-items: center; gap: 0; max-width: 100%; }
      .pk-wc--analog .pk-wc-city { font-size: .8rem; max-width: 100%; }
      .pk-wc--analog .pk-wc-meta {
        font-size: .7rem; flex-wrap: wrap; justify-content: center; column-gap: .35rem; row-gap: 0;
        max-width: 100%; white-space: normal;
      }
      .pk-wc--analog .pk-wc-meta .pk-lt { max-width: 100%; overflow: hidden; text-overflow: ellipsis; }
      /* Five or six places: two rows of three. */
      .pk-wc--analog:has(.pk-wc-row:nth-child(5)) .pk-wc-row { flex: 1 1 calc(33.3% - 12px); }
      .pk-wc--analog:has(.pk-wc-row:nth-child(5)) .pk-clock-face { width: min(100%, calc(50cqh - 64px), 16rem); }
      .pk-wc--analog .pk-wc-time { font-size: .8rem; font-weight: 500; }
      @container pkw (max-aspect-ratio: 1 / 1) {
        .pk-wc--analog .pk-wc-row { flex: 1 1 calc(50% - 12px); }
        .pk-wc--analog .pk-clock-face { width: min(100%, calc(50cqh - 64px), 16rem); }
      }
      /* Too low or too narrow for dials: the list. */
      @container pkw (max-height: 109px), (max-width: 139px) {
        .pk-wc--analog { flex-direction: column; flex-wrap: nowrap; gap: 0; padding: 2px 12px 4px; }
        .pk-wc--analog .pk-wc-row { flex: 1 0 1.4rem; flex-direction: row; gap: .75rem; }
        .pk-wc--analog .pk-clock-face { display: none; }
        .pk-wc--analog .pk-wc-name { flex: 1 1 auto; flex-direction: row; align-items: baseline; gap: .5rem; }
        .pk-wc--analog .pk-wc-time { font-size: clamp(.85rem, min(calc(100cqh / var(--pk-n) * .5), 9cqw), 2.6rem); font-weight: 600; }
      }

      @container pkw (max-width: 139px) {
        .pk-wc--analog .pk-wc-row { flex-direction: column; align-items: flex-start; gap: 0; flex-basis: 2.3rem; }
        .pk-wc--analog .pk-wc-name { flex: none; }
      }

      /* ── Countdown ────────────────────────────────────────────────────
         Like the clock: everything rendered, the box decides. */
      .pk-cd {
        --pk-hs: 60; --pk-ws: 24;
        height: 100%; display: flex; flex-direction: column; align-items: center; justify-content: center;
        gap: .25rem; padding: 6px 12px; text-align: center; min-height: 0;
      }
      .pk-cd:has(.pk-lt-dshort:not(:empty)) { --pk-ws: 17; }
      .pk-cd-label { display: none; font-weight: 500; max-width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
      .pk-cd-caption, .pk-cd-meta {
        display: none; font-size: .8rem; max-width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;
        color: color-mix(in oklab, var(--color-base-content) 72%, transparent);
      }
      .pk-cd-digits {
        font-weight: 600; line-height: 1; white-space: nowrap;
        font-size: clamp(.95rem, min(calc(var(--pk-hs) * 1cqh), calc(var(--pk-ws) * 1cqw)), 6.5rem);
      }
      .pk-cd--digital .pk-cd-digits { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-weight: 500; }
      .pk-cd .pk-lt-sec { display: none; color: color-mix(in oklab, var(--color-base-content) 55%, transparent); }
      .pk-cd .pk-lt-days { display: none; }
      .pk-cd .pk-lt-dshort, .pk-cd .pk-lt-days { color: color-mix(in oklab, var(--color-base-content) 80%, transparent); }
      .pk-cd-since { display: none; }
      .pk-cd:has(.pk-lt[data-past]) .pk-cd-left { display: none; }
      .pk-cd:has(.pk-lt[data-past]) .pk-cd-since { display: inline; }
      .pk-cd-done {
        display: none; font-weight: 600; line-height: 1.15; max-width: 100%; overflow: hidden;
        font-size: clamp(.75rem, min(28cqh, 8cqw), 3.5rem);
      }
      .pk-cd--message:has(.pk-lt[data-past]) .pk-cd-digits,
      .pk-cd--message:has(.pk-lt[data-past]) .pk-cd-caption { display: none; }
      .pk-cd--message:has(.pk-lt[data-past]) .pk-cd-done { display: block; }
      @container pkw (min-width: 190px) and (min-height: 56px) {
        .pk-cd .pk-lt-sec { display: inline; }
        .pk-cd { --pk-ws: 16; }
        .pk-cd:has(.pk-lt-dshort:not(:empty)) { --pk-ws: 12; }
      }
      @container pkw (min-height: 72px) and (min-width: 150px) {
        .pk-cd-label { display: block; }
        .pk-cd--labelled { --pk-hs: 46; }
      }
      @container pkw (min-height: 118px) and (min-width: 170px) {
        .pk-cd-caption, .pk-cd-meta { display: block; }
        .pk-cd { --pk-hs: 36; }
        .pk-cd--labelled { --pk-hs: 28; }
      }
      @container pkw (min-width: 420px) and (min-height: 150px) {
        .pk-cd .pk-lt-days { display: inline; }
        .pk-cd .pk-lt-dshort { display: none; }
        .pk-cd:has(.pk-lt-days:not(:empty)) { --pk-ws: 8.5; }
      }
      /* A narrow, tall box: no seconds, so the rest can grow (as the clock). */
      @container pkw (max-width: 259px) and (max-aspect-ratio: 4 / 5) {
        .pk-cd .pk-lt-sec { display: none; }
        .pk-cd { --pk-ws: 24; }
        .pk-cd:has(.pk-lt-dshort:not(:empty)) { --pk-ws: 17; }
      }
      /* Narrower still: the days over the clock. */
      @container pkw (max-width: 139px) {
        .pk-cd .pk-lt-dshort { display: block; }
        .pk-cd:has(.pk-lt-dshort:not(:empty)) { --pk-ws: 24; }
      }

      @media (prefers-reduced-motion: reduce) {
        .pk-hand { animation-play-state: paused; }
        .pk-hand--s { display: none !important; }
      }
    </style>
    <PhoenixKitDashboards.Charts.styles />
    """
  end
end
