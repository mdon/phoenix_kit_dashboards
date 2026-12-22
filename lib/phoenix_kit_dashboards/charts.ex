defmodule PhoenixKitDashboards.Charts do
  @moduledoc """
  Figures and charts for widgets, refined once and reused (the boss,
  2026-12-21: "if we make a chart, any widget that needs a chart gets a good,
  working one"). Each fills a `frame/1` body and follows the box's real size
  with container queries, like the clock.

      import PhoenixKitDashboards.Charts

    * `stat/1` — one figure: its label, the number, and optionally how it
      compares ("▲ 5 more than last month", coloured by whether up is good)
      and a small trend line.
    * `progress/1` — how far a figure is toward a whole or a target
      ("€605k of €700k"), with an optional target mark and overrun.
    * `bars/1` — horizontal bars, one per category, optionally split into
      segments; long lists show whole rows only.
    * `columns/1` — vertical columns over time or buckets, optionally
      stacked, with a legend.
    * `line/1` — one or two series over time, the latest values in words,
      gaps and negative values, an optional target line.
    * `rows/1` — a list of records: title, detail, badge, words, link.

  **How they are drawn** (the panel's design review, 2026-12-21): bars and
  columns are HTML (real text, real links, readable in any box); SVG is used
  only for a line's geometry, stretched to the box with no text inside it —
  every label is HTML. Lengths travel as `--v` custom properties in `style`
  attributes, which a nonce-only CSP allows (`style-src-attr`, core's CSP
  guide), and no JavaScript is involved.

  ## Conventions (the same in every component)

    * **Numbers for geometry, words for display.** A numeric `value` sets a
      length; `display` is the words shown for it (`Format` makes them), so a
      component never guesses a currency or a language. Only `stat/1` takes
      its `value` as words — it draws no geometry.
    * **`label`** on a chart is its accessible name (what a screen reader
      announces for the whole chart); on `stat/1` and `progress/1` it is the
      visible caption.
    * **Colours** are theme names (`"primary"`, `"success"`, `"warning"`,
      `"error"`, `"info"`, `"secondary"`, `"accent"`, `"neutral"`), so light
      and dark both work. **`tone`** is `:good`, `:warn` or `:bad` wherever
      it appears; its text colours are mixed toward the text colour so they
      stay readable on white.
    * **Missing values:** `nil` in a line is a gap; elsewhere it counts as
      0. **Negative values:** a line draws them below a zero line; bars,
      columns and progress draw lengths and treat a negative as 0.
    * **Scale:** bars, columns and line take a numeric `max` (and line a
      `min`) to fix the scale — 0–100 for percentages, say; without it the
      data sets it. A value beyond `max` is drawn full and marked.
    * **Links:** `href` is followed with LiveView navigation (`navigate`).
    * **Long lists:** components show the whole rows that fit and drop the
      rest; a caller passing hundreds should cap them and say how many in
      the frame's footer.
  """

  use Phoenix.Component
  use Gettext, backend: PhoenixKitDashboards.Gettext

  @colors ~w(primary secondary accent info success warning error neutral)

  @doc "The CSS colour for a theme colour name (unknown names are `neutral`)."
  def color(name) when name in @colors and name != "neutral", do: "var(--color-#{name})"
  def color(_), do: "color-mix(in oklab, var(--color-base-content) 38%, transparent)"

  @doc ~s{The theme colour of a daisyUI badge class (`"badge-success"` → `"success"`).}
  def badge_color("badge-" <> name) when name in @colors, do: name
  def badge_color(_), do: "neutral"

  # ── stat ──────────────────────────────────────────────────────────────

  @doc """
  One figure.

  `value` is the figure in words ("€1,594,547"); `short` a compact form for a
  narrow box ("€1.6M"; the full one stays for screen readers). `delta` is the
  change against the comparison (a number; 0 is "no change"), `better` which
  way is good (`:up`, `:down`, or `:none` — the default — for a figure where
  more is neither good nor bad, shown in the plain text colour), `delta_text`
  its words ("5 more than last month"). With no delta, `note` takes the line
  instead ("Comparison from 18 Jan"), so tiles side by side keep one height.
  `tone` colours the number itself (`:bad` for an overdue count above zero).
  `trend` is a list of numbers (nil = a gap), oldest first, drawn as a small
  line in `trend_color` when the box is tall enough.
  """
  attr(:label, :string, required: true)
  attr(:value, :string, required: true)
  attr(:short, :string, default: nil, doc: "a compact value (\"€1.6M\") for a narrow box")
  attr(:delta, :any, default: nil)
  attr(:better, :atom, default: :none, values: [:up, :down, :none])
  attr(:delta_text, :string, default: nil)
  attr(:note, :string, default: nil)
  attr(:tone, :atom, default: nil, values: [nil, :good, :warn, :bad])
  attr(:trend, :list, default: nil)
  attr(:trend_color, :string, default: "primary")
  attr(:href, :string, default: nil)

  def stat(assigns) do
    trend = if assigns.trend in [nil, []], do: nil, else: assigns.trend

    assigns =
      assign(assigns,
        trend: trend,
        chars: max(String.length(assigns.value), 3),
        short_chars: max(String.length(assigns.short || ""), 3),
        mood: mood(assigns.delta, assigns.better),
        geo: trend && geometry([trend], nil, nil, :edge)
      )

    ~H"""
    <div
      class={[
        "pk-stat",
        @tone && "pk-stat--#{@tone}",
        @trend && "pk-stat--trend",
        @short && @short != @value && "pk-stat--short"
      ]}
      style={"--pk-chars: #{@chars}; --pk-short-chars: #{@short_chars}"}
    >
      <span class="pk-stat-label">{@label}</span>
      <.maybe_link href={@href} class="pk-stat-value">
        <span class="pk-stat-full">{@value}</span>
        <span :if={@short} class="pk-stat-short" aria-hidden="true">{@short}</span>
      </.maybe_link>
      <span :if={@delta != nil and @delta_text} class={"pk-stat-delta pk-stat-delta--#{@mood}"}>
        <svg :if={@delta != 0} class="pk-stat-arrow" viewBox="0 0 10 10" aria-hidden="true">
          <path d={if @delta > 0, do: "M5 1.5 9 8H1z", else: "M5 8.5 9 2H1z"} />
        </svg>
        <span class="pk-stat-words">{@delta_text}</span>
        <span :if={@mood in [:good, :bad]} class="sr-only">
          ({if @mood == :good, do: gettext("better"), else: gettext("worse")})
        </span>
      </span>
      <span :if={@delta == nil and @note} class="pk-stat-delta pk-stat-note">
        <span class="pk-stat-words">{@note}</span>
      </span>
      <svg
        :if={@trend}
        class="pk-stat-trend"
        viewBox="0 0 100 100"
        preserveAspectRatio="none"
        aria-hidden="true"
        style={"--c: #{color(@trend_color)}"}
      >
        <path class="pk-line-area" d={hd(@geo.areas)} />
        <polyline :for={p <- hd(@geo.lines)} class="pk-line-stroke" points={p} />
      </svg>
    </div>
    """
  end

  defp mood(nil, _better), do: :none
  defp mood(delta, _better) when delta == 0, do: :flat
  defp mood(_delta, :none), do: :plain
  defp mood(delta, :up), do: if(delta > 0, do: :good, else: :bad)
  defp mood(delta, :down), do: if(delta < 0, do: :good, else: :bad)

  # ── progress ──────────────────────────────────────────────────────────

  @doc """
  How far a figure is toward a whole: "€605k of €700k", "34 of 40 slots".

  `value` and `max` are numbers (`max` is the full track; without it,
  `target` or the value itself); `display` the words for the value,
  `max_display` the words for the whole ("of €700k"). `target`, when it
  differs from `max`, is drawn as a mark on the track with `target_display`
  beside it. A value beyond `max` fills the track and is marked as over.
  `color` is the fill (`"primary"`); `tone` colours the words.
  """
  attr(:label, :string, required: true)
  attr(:value, :any, required: true)
  attr(:max, :any, default: nil)
  attr(:target, :any, default: nil)
  attr(:display, :string, default: nil)
  attr(:max_display, :string, default: nil)
  attr(:target_display, :string, default: nil)
  attr(:note, :string, default: nil)
  attr(:color, :string, default: "primary")
  attr(:tone, :atom, default: nil, values: [nil, :good, :warn, :bad])
  attr(:href, :string, default: nil)

  def progress(assigns) do
    value = num(assigns.value)
    whole = num(assigns.max || assigns.target || value)
    whole = if whole > 0, do: whole, else: 1

    assigns =
      assign(assigns,
        fill: pct(value, whole),
        over?: value > whole,
        mark: assigns.target && assigns.target != assigns.max && pct(num(assigns.target), whole)
      )

    ~H"""
    <div class={["pk-progress", @tone && "pk-tone--#{@tone}", @over? && "pk-progress--over"]}>
      <.maybe_link href={@href} class="pk-progress-in">
        <span class="pk-progress-head">
          <span class="pk-progress-label">{@label}</span>
          <span class="pk-progress-words">
            <b :if={@display}>{@display}</b>
            <span :if={@max_display} class="pk-progress-of">{@max_display}</span>
          </span>
        </span>
        <span
          class="pk-progress-track"
          role="meter"
          aria-label={@label}
          aria-valuemin="0"
          aria-valuemax={whole_for_aria(@max, @target, @value)}
          aria-valuenow={num(@value)}
          aria-valuetext={Enum.join(Enum.reject([@display, @max_display], &is_nil/1), " ")}
        >
          <span :if={@fill > 0} class="pk-progress-fill" style={"--v: #{@fill}%; --c: #{color(@color)}"}></span>
          <span :if={@mark} class="pk-progress-mark" style={"--v: #{@mark}%"}></span>
        </span>
        <span :if={@note || @target_display || @over?} class="pk-progress-foot">
          <span :if={@note} class="truncate">{@note}</span>
          <span :if={@target_display} class="pk-progress-target">{@target_display}</span>
          <span :if={@over? and is_nil(@target_display)} class="pk-progress-target">
            {gettext("over")}
          </span>
        </span>
      </.maybe_link>
    </div>
    """
  end

  defp whole_for_aria(max, target, value), do: num(max || target || value)

  # ── bars ──────────────────────────────────────────────────────────────

  @doc """
  Horizontal bars. Each item: `%{label, value, display}` and optionally
  `key`, `href`, `color` (a theme name) or `segments` (`[%{value, color,
  label, display}]`, splitting the bar; their sum is the bar's length and
  `value` may then be left out). Bars are scaled to the largest bar, or to
  `max`. Rows that do not fit the box are left out whole, never cut.
  """
  attr(:items, :list, required: true)
  attr(:max, :any, default: nil)

  attr(:legend, :list,
    default: [],
    doc: "[{label, color}] or [%{label, color}] for segmented bars"
  )

  attr(:label, :string, default: nil, doc: "what the bars show, for screen readers")

  def bars(assigns) do
    totals = Enum.map(assigns.items, &total/1)

    # Every row's value column as wide as the widest, so the bars line up.
    vch =
      assigns.items
      |> Enum.map(&String.length(to_string(&1[:display] || "")))
      |> Enum.max(fn -> 0 end)

    assigns =
      assign(assigns, scale: scale(assigns.max, totals), totals: totals, vch: vch)

    ~H"""
    <div class="pk-bars-wrap">
      <ul class="pk-bars" aria-label={@label} style={"--pk-vch: #{@vch}"}>
        <li :for={{item, tot} <- Enum.zip(@items, @totals)} class="pk-bar">
          <.maybe_link href={item[:href]} class="pk-bar-row">
            <span class="pk-bar-label" title={item.label}>{item.label}</span>
            <span class={["pk-bar-track", tot > @scale && "pk-bar-track--over"]}>
              <%= if item[:segments] do %>
                <span
                  :for={seg <- item.segments}
                  :if={num(seg.value) > 0}
                  class="pk-bar-fill"
                  style={"--v: #{pct(seg.value, @scale)}%; --c: #{color(seg[:color])}"}
                  title={seg_title(seg)}
                >
                </span>
              <% else %>
                <span
                  :if={num(item[:value]) > 0}
                  class="pk-bar-fill pk-bar-fill--one"
                  style={"--v: #{pct(item[:value], @scale)}%; --c: #{color(item[:color] || "primary")}"}
                >
                </span>
              <% end %>
            </span>
            <span class="pk-bar-value">{item[:display]}</span>
            <span :if={item[:segments]} class="sr-only">{segments_words(item.segments)}</span>
          </.maybe_link>
        </li>
      </ul>
      <.legend :if={@legend != []} entries={@legend} />
    </div>
    """
  end

  # ── columns ───────────────────────────────────────────────────────────

  @doc """
  Vertical columns. Each item: `%{label, segments: [%{value, color, label,
  display}]}` (one segment for a plain column — or just `value` and
  `color`) and optionally `key`, `display` (the words over the column),
  `href`, `minor: true` (its axis label is left out when the box is narrow —
  e.g. every month but the quarters), `short` (an axis label for a narrow
  box: "4 Jan" for "w/c 4 Jan") and `tone` (`:bad` for an "overdue" column).
  Columns are scaled to the largest total, or to `max`. `values` shows the
  words over each column: `:auto` (hidden when they would crowd), `true`,
  `false`.
  """
  attr(:items, :list, required: true)
  attr(:legend, :list, default: [])
  attr(:label, :string, default: nil)
  attr(:max, :any, default: nil)
  attr(:values, :any, default: :auto, values: [:auto, true, false])

  def columns(assigns) do
    items = Enum.map(assigns.items, &with_segments/1)
    totals = Enum.map(items, &total/1)

    assigns =
      assign(assigns,
        items: items,
        totals: totals,
        scale: scale(assigns.max, totals),
        many?: length(items) > 8
      )

    ~H"""
    <div class={[
      "pk-cols-wrap",
      @many? && "pk-cols--many",
      @values == true && "pk-cols--values",
      @values == false && "pk-cols--novalues"
    ]}>
      <ol class="pk-cols" aria-label={@label} style={"--n: #{max(length(@items), 1)}"}>
        <li
          :for={{item, tot} <- Enum.zip(@items, @totals)}
          class={["pk-col", item[:minor] && "pk-col--minor", item[:tone] && "pk-col--#{item.tone}"]}
        >
          <.maybe_link href={item[:href]} class="pk-col-in">
            <span class="pk-col-plot">
              <span
                class={["pk-col-stack", tot > @scale && "pk-col-stack--over"]}
                style={"--v: #{pct(tot, @scale)}%"}
              >
                <span class="pk-col-value">{item[:display]}</span>
                <span
                  :for={seg <- Enum.reverse(item.segments)}
                  :if={num(seg.value) > 0}
                  class="pk-col-seg"
                  style={"--s: #{num(seg.value)}; --c: #{color(seg[:color])}"}
                  title={seg_title(seg)}
                >
                </span>
              </span>
            </span>
            <span class="pk-col-x" title={item.label}>
              <span class={item[:short] && "pk-x-full"}>{item.label}</span>
              <span :if={item[:short]} class="pk-x-short" aria-hidden="true">{item.short}</span>
            </span>
            <span :if={length(item.segments) > 1} class="sr-only">{segments_words(item.segments)}</span>
          </.maybe_link>
        </li>
      </ol>
      <.legend :if={@legend != []} entries={@legend} />
    </div>
    """
  end

  defp with_segments(%{segments: s} = item) when is_list(s), do: item

  defp with_segments(item),
    do: Map.put(item, :segments, [%{value: item[:value], color: item[:color] || "primary"}])

  # ── line ──────────────────────────────────────────────────────────────

  @doc """
  One or two series over the same steps. `series`: `[%{label, color,
  values, display}]` — `values` are numbers (`nil` leaves a gap), `display`
  the words for the series' latest value, shown in the legend. `x`: one
  label per step (`%{label, minor}`); minor labels drop out when narrow.

  The scale runs from `min` (default: 0, or below the lowest value when one
  is negative — a zero line is then drawn) to `max` (default: a round number
  just above the highest). `format` turns a number into words for the scale
  and the screen-reader table (default: the number as it is). `target`
  draws a dashed reference line at that value, named by `target_label`.
  """
  attr(:series, :list, required: true)
  attr(:x, :list, required: true)
  attr(:label, :string, default: nil)
  attr(:min, :any, default: nil)
  attr(:max, :any, default: nil)
  attr(:format, :any, default: nil, doc: "fn number -> words, for the scale and the table")
  attr(:target, :any, default: nil)
  attr(:target_label, :string, default: nil)

  def line(assigns) do
    fmt = assigns.format || (&plain/1)
    geo = geometry(Enum.map(assigns.series, & &1.values), assigns.min, assigns.max, :slot)

    assigns =
      assign(assigns,
        fmt: fmt,
        geo: geo,
        target_y: assigns.target && y_of(num(assigns.target), geo.lo, geo.hi)
      )

    ~H"""
    <figure class="pk-line" aria-label={@label}>
      <figcaption class="pk-legend pk-line-legend">
        <span :for={s <- @series} class="pk-legend-item">
          <span class="pk-legend-swatch" style={"--c: #{color(s.color)}"}></span>
          <span class="truncate">{s.label}</span>
          <b :if={s[:display]}>{s.display}</b>
        </span>
        <span :if={@target_label} class="pk-legend-item">
          <span class="pk-legend-swatch pk-legend-swatch--target"></span>
          <span class="truncate">{@target_label}</span>
        </span>
      </figcaption>
      <div class="pk-line-plot" style={"--n: #{max(length(@x), 1)}; --zero: #{@geo.zero}%"}>
        <span class="pk-line-top">{@fmt.(@geo.hi)}</span>
        <span :if={@geo.lo < 0} class="pk-line-bottom">{@fmt.(@geo.lo)}</span>
        <svg viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true">
          <line :if={@geo.lo < 0} class="pk-line-zero" x1="0" x2="100" y1={@geo.zero} y2={@geo.zero} />
          <g :for={{s, i} <- Enum.with_index(@series)} style={"--c: #{color(s.color)}"}>
            <path :if={i == 0} class="pk-line-area" d={Enum.at(@geo.areas, i)} />
            <polyline :for={p <- Enum.at(@geo.lines, i)} class="pk-line-stroke" points={p} />
          </g>
          <line :if={@target_y} class="pk-line-target" x1="0" x2="100" y1={@target_y} y2={@target_y} />
        </svg>
      </div>
      <ol class="pk-line-x" style={"--n: #{max(length(@x), 1)}"} aria-hidden="true">
        <li :for={x <- @x} class={x[:minor] && "pk-col--minor"}>{x.label}</li>
      </ol>
      <table class="sr-only">
        <tr>
          <th></th>
          <th :for={x <- @x}>{x.label}</th>
        </tr>
        <tr :for={s <- @series}>
          <th>{s.label}</th>
          <td :for={v <- s.values}>{if v == nil, do: "–", else: @fmt.(v)}</td>
        </tr>
      </table>
    </figure>
    """
  end

  defp plain(n) when is_float(n),
    do: n |> Float.round(2) |> to_string() |> String.replace_suffix(".0", "")

  defp plain(n), do: to_string(n)

  # ── rows ──────────────────────────────────────────────────────────────

  @doc """
  A list of records. Each item: `%{title}` and optionally `key`, `detail`
  (a second, quieter line), `badge` (`{label, "success"}` — a theme name or a
  daisyUI class such as `"badge-ghost"`), `display`
  (words at the end, e.g. "3 days late"), `tone` (`:good` / `:warn` / `:bad`
  colours those words) and `href`. Whole rows only.
  """
  attr(:items, :list, required: true)
  attr(:label, :string, default: nil)

  def rows(assigns) do
    ~H"""
    <ul class="pk-rows" aria-label={@label}>
      <li :for={item <- @items} class="pk-row">
        <.maybe_link href={item[:href]} class="pk-row-in">
          <span class="pk-row-main">
            <span class="pk-row-title" title={item.title}>{item.title}</span>
            <span :if={item[:badge]} class={["badge badge-sm shrink-0", badge_class(elem(item.badge, 1))]}>
              {elem(item.badge, 0)}
            </span>
          </span>
          <span :if={item[:detail] || item[:display]} class="pk-row-sub">
            <span class="pk-row-detail" title={item[:detail]}>{item[:detail]}</span>
            <span
              :if={item[:display]}
              class={["pk-row-value", item[:tone] && "pk-tone--#{item.tone}"]}
            >
              {item.display}
            </span>
          </span>
        </.maybe_link>
      </li>
    </ul>
    """
  end

  # ── shared pieces ─────────────────────────────────────────────────────

  attr(:entries, :list, required: true)

  defp legend(assigns) do
    ~H"""
    <div class="pk-legend pk-legend--foot">
      <span :for={{label, c} <- Enum.map(@entries, &entry/1)} class="pk-legend-item">
        <span class="pk-legend-swatch" style={"--c: #{color(c)}"}></span>
        <span class="truncate">{label}</span>
      </span>
    </div>
    """
  end

  defp entry({label, color}), do: {label, color}
  defp entry(%{label: label} = e), do: {label, e[:color]}

  attr(:href, :string, default: nil)
  attr(:class, :string, required: true)
  slot(:inner_block, required: true)

  defp maybe_link(%{href: nil} = assigns),
    do: ~H"""
    <div class={@class}>{render_slot(@inner_block)}</div>
    """

  defp maybe_link(assigns),
    do: ~H"""
    <.link navigate={@href} class={[@class, "pk-linked"]}>{render_slot(@inner_block)}</.link>
    """

  defp badge_class("badge-" <> _ = class), do: class
  defp badge_class(name) when name in @colors, do: "badge-" <> name
  defp badge_class(other), do: other

  defp seg_title(seg) do
    case {seg[:label], seg[:display] || seg.value} do
      {nil, _} -> nil
      {label, words} -> "#{label}: #{words}"
    end
  end

  defp segments_words(segments) do
    segments
    |> Enum.filter(&(&1[:label] && num(&1.value) > 0))
    |> Enum.map_join(", ", &"#{&1.label} #{&1[:display] || &1.value}")
  end

  defp total(%{segments: segs}) when is_list(segs),
    do: segs |> Enum.map(&num(&1.value)) |> Enum.sum()

  defp total(item), do: num(item[:value])

  # The length a scale runs to: `max` when given and positive, else the
  # largest total, else 1 (an all-zero chart).
  defp scale(max, _totals) when is_number(max) and max > 0, do: max

  defp scale(_max, totals) do
    top = Enum.max([0 | totals])
    if top > 0, do: top, else: 1
  end

  # A number for geometry: nil, a non-number and a negative are 0.
  defp num(v) when is_number(v) and v > 0, do: v
  defp num(_), do: 0

  @doc false
  # A share of `scale` as a percentage for CSS, 0–100, exact (no minimum:
  # a visible sliver for a tiny value is CSS's `min-width`, not a lie in the
  # number).
  def pct(v, scale) do
    v = num(v)

    if v == 0 or not (is_number(scale) and scale > 0),
      do: 0,
      else: Float.round(min(v / scale * 100, 100.0), 2)
  end

  @doc false
  # A scale top that reads well: 1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6 or 8 times
  # a power of ten — close enough above the data that a line uses the height.
  def nice_max(v) when not is_number(v) or v <= 0, do: 1

  def nice_max(v) do
    mag = :math.pow(10, Float.floor(:math.log10(v)))
    step = Enum.find([1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10], &(&1 * mag >= v * 0.999_999))
    if step * mag == trunc(step * mag), do: trunc(step * mag), else: step * mag
  end

  @doc false
  # Line geometry for several series on one scale. Returns `%{lo, hi, zero,
  # lines, areas}`: `lines` per series is a list of polylines (one per run
  # of non-nil values — a gap splits it; a run of one point is drawn as a
  # dot), `areas` per series one path filling each run down to the zero
  # line. `align` `:slot` centres each point over its label; `:edge` runs
  # from the very left to the very right (a figure's trend).
  def geometry(series_values, min \\ nil, max \\ nil, align \\ :slot) do
    nums = series_values |> List.flatten() |> Enum.filter(&is_number/1)
    {lo, hi} = bounds(nums, min, max)
    zero = y_of(0, lo, hi)
    n = series_values |> Enum.map(&length/1) |> Enum.max(fn -> 0 end)

    runs =
      Enum.map(series_values, fn values ->
        values
        |> Enum.with_index()
        |> Enum.chunk_by(fn {v, _} -> is_number(v) end)
        |> Enum.filter(fn [{v, _} | _] -> is_number(v) end)
        |> Enum.map(fn run ->
          Enum.map(run, fn {v, i} -> {x_at(i, n, align), y_of(v, lo, hi)} end)
        end)
      end)

    %{
      lo: lo,
      hi: hi,
      zero: zero,
      lines: Enum.map(runs, fn rs -> Enum.map(rs, &polyline/1) end),
      areas: Enum.map(runs, fn rs -> Enum.map_join(rs, " ", &area(&1, zero)) end)
    }
  end

  @doc false
  # The points of one series as one polyline (kept for callers and tests;
  # nil values count as gaps only in `geometry/4`).
  def points(values, scale \\ nil, align \\ :slot) do
    %{lines: [lines]} = geometry([values], nil, scale, align)
    Enum.join(lines, " ")
  end

  defp bounds(nums, min, max) do
    hi =
      cond do
        is_number(max) -> max
        nums == [] -> 1
        Enum.max(nums) > 0 -> nice_max(Enum.max(nums))
        true -> 0
      end

    lo =
      cond do
        is_number(min) -> min
        nums != [] and Enum.min(nums) < 0 -> -nice_max(-Enum.min(nums))
        true -> 0
      end

    if hi > lo, do: {lo, hi}, else: {lo, lo + 1}
  end

  defp y_of(v, lo, hi), do: Float.round((hi - v) / (hi - lo) * 100, 2)

  defp polyline([{x, y}]), do: "#{x},#{y} #{x},#{y}"
  defp polyline(pts), do: Enum.map_join(pts, " ", fn {x, y} -> "#{x},#{y}" end)

  defp area([{_x, _y}], _zero), do: ""

  defp area([{x0, _} | _] = pts, zero) do
    {xn, _} = List.last(pts)

    "M#{x0},#{zero} " <>
      Enum.map_join(pts, " ", fn {x, y} -> "L#{x},#{y}" end) <> " L#{xn},#{zero} Z"
  end

  defp x_at(_i, 1, :edge), do: 50.0
  defp x_at(i, n, :edge), do: Float.round(i / (n - 1) * 100, 2)
  defp x_at(i, n, :slot), do: Float.round((i + 0.5) / max(n, 1) * 100, 2)

  # ── CSS ───────────────────────────────────────────────────────────────

  @doc false
  def styles(assigns) do
    ~H"""
    <style nonce={PhoenixKitDashboards.Web.CSP.nonce(:style)}>
      .pk-stat, .pk-progress, .pk-bars-wrap, .pk-cols-wrap, .pk-line, .pk-rows {
        --pk-muted: color-mix(in oklab, var(--color-base-content) 62%, transparent);
        /* Tone colours for TEXT, mixed toward the text colour so amber and
           green stay readable on white (raw warning is ~1.7:1). */
        --pk-good: color-mix(in oklab, var(--color-success) 72%, var(--color-base-content));
        --pk-warn: color-mix(in oklab, var(--color-warning) 52%, var(--color-base-content));
        --pk-bad: color-mix(in oklab, var(--color-error) 80%, var(--color-base-content));
      }
      .pk-linked { color: inherit; text-decoration: none; }
      .pk-tone--good { color: var(--pk-good); }
      .pk-tone--warn { color: var(--pk-warn); }
      .pk-tone--bad { color: var(--pk-bad); }

      /* ── stat ── */
      .pk-stat {
        height: 100%; min-height: 0; display: flex; flex-direction: column; justify-content: center;
        gap: .2rem; padding: 6px 14px; line-height: 1.1; color: var(--color-base-content);
      }
      .pk-stat-label {
        font-size: clamp(.7rem, 10cqh, .9rem); font-weight: 500; color: var(--pk-muted); line-height: 1.2;
        overflow: hidden; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2;
      }
      .pk-stat-value {
        font-weight: 650; letter-spacing: -.02em; line-height: 1; white-space: nowrap;
        font-variant-numeric: tabular-nums lining-nums;
        font-size: clamp(1rem, min(46cqh, calc(128cqw / var(--pk-chars))), 3.6rem);
      }
      a.pk-stat-value:hover { text-decoration: underline; }
      .pk-stat-short { display: none; }
      .pk-stat-words { min-width: 0; overflow: hidden; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-height: 1.2; }
      .pk-stat--bad .pk-stat-value { color: var(--pk-bad); }
      .pk-stat--warn .pk-stat-value { color: var(--pk-warn); }
      .pk-stat--good .pk-stat-value { color: var(--pk-good); }
      .pk-stat-delta {
        display: none; align-items: center; gap: .3rem; min-width: 0;
        font-size: clamp(.7rem, 8.5cqh, .875rem); font-weight: 500; color: var(--pk-muted);
      }
      .pk-stat-arrow { width: .7em; height: .7em; flex: none; fill: currentColor; align-self: flex-start; margin-top: .3em; }
      .pk-stat-delta--good { color: var(--pk-good); }
      .pk-stat-delta--bad { color: var(--pk-bad); }
      .pk-stat-delta--plain, .pk-stat-delta--flat { color: color-mix(in oklab, var(--color-base-content) 78%, transparent); }
      .pk-stat-note { font-weight: 400; color: color-mix(in oklab, var(--color-base-content) 60%, transparent); }
      .pk-stat-trend { display: none; width: 100%; min-height: 0; flex: 1 1 0; max-height: 40%; overflow: visible; }
      .pk-stat-trend:dir(rtl), .pk-line-plot svg:dir(rtl) { transform: scaleX(-1); }

      /* ── lines (shared by stat trends and line/1) ── */
      .pk-line-stroke { fill: none; stroke: var(--c, var(--color-primary)); stroke-width: 2; vector-effect: non-scaling-stroke; stroke-linejoin: round; stroke-linecap: round; }
      .pk-line-area { fill: color-mix(in oklab, var(--c, var(--color-primary)) 14%, transparent); stroke: none; }
      .pk-line-zero { stroke: color-mix(in oklab, var(--color-base-content) 30%, transparent); stroke-width: 1; vector-effect: non-scaling-stroke; }
      .pk-line-target { stroke: var(--color-base-content); stroke-width: 1.5; stroke-dasharray: 5 4; vector-effect: non-scaling-stroke; opacity: .7; }

      /* ── progress ── */
      .pk-progress { height: 100%; min-height: 0; display: flex; flex-direction: column; justify-content: center; padding: 6px 14px; }
      .pk-progress-in { display: flex; flex-direction: column; gap: 6px; min-width: 0; }
      .pk-progress-head { display: flex; align-items: baseline; justify-content: space-between; gap: .5rem; min-width: 0; }
      .pk-progress-label { font-size: .8125rem; font-weight: 500; color: var(--pk-muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      .pk-progress-words { white-space: nowrap; font-variant-numeric: tabular-nums; font-size: .8125rem; }
      .pk-progress-words b { font-size: clamp(.9rem, 14cqh, 1.6rem); font-weight: 650; }
      .pk-progress-of { color: var(--pk-muted); margin-inline-start: .3em; }
      .pk-progress-track {
        position: relative; display: block; height: clamp(8px, 9cqh, 16px); border-radius: 999px;
        background: color-mix(in oklab, var(--color-base-content) 8%, transparent); overflow: visible;
      }
      .pk-progress-fill { position: absolute; inset-block: 0; inset-inline-start: 0; width: var(--v); background: var(--c); border-radius: 999px; min-width: 2px; }
      .pk-progress--over .pk-progress-fill { box-shadow: inset -6px 0 0 color-mix(in oklab, var(--color-error) 70%, transparent); }
      .pk-progress-mark { position: absolute; inset-block: -3px; inset-inline-start: var(--v); width: 2px; margin-inline-start: -1px; background: var(--color-base-content); border-radius: 1px; }
      .pk-progress-foot { display: flex; justify-content: space-between; gap: .5rem; font-size: .75rem; color: var(--pk-muted); min-width: 0; }
      .pk-progress-target { white-space: nowrap; margin-inline-start: auto; }
      .pk-progress--over .pk-progress-target { color: var(--pk-bad); font-weight: 600; }

      /* ── bars ── */
      .pk-bars-wrap { height: 100%; min-height: 0; display: flex; flex-direction: column; padding: 4px 12px 8px; gap: 6px; }
      .pk-bars {
        flex: 1 1 0; min-height: 0; display: flex; flex-direction: column; flex-wrap: wrap;
        align-content: flex-start; overflow: hidden; row-gap: clamp(4px, 3cqh, 18px); column-gap: 100px;
      }
      .pk-bar { width: 100%; flex: none; }
      .pk-bar-row {
        display: grid; grid-template-columns: minmax(0, var(--pk-bar-label, 34%)) minmax(0, 1fr) auto; align-items: center;
        column-gap: .6rem; font-size: clamp(.8125rem, 2.6cqh, 1rem); line-height: 1.25; min-height: 1.4rem;
      }
      .pk-bar-row.pk-linked:hover .pk-bar-label { text-decoration: underline; }
      .pk-bar-label { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; color: color-mix(in oklab, var(--color-base-content) 82%, transparent); }
      .pk-bar-track {
        display: flex; height: clamp(8px, 3.6cqh, 18px); border-radius: 999px; overflow: hidden;
        background: color-mix(in oklab, var(--color-base-content) 7%, transparent);
      }
      .pk-bar-track--over { box-shadow: inset -3px 0 0 var(--color-error); }
      .pk-bar-fill { width: var(--v); background: var(--c); flex: none; }
      .pk-bar-fill--one { min-width: 2px; }
      .pk-bar-fill + .pk-bar-fill { box-shadow: -1px 0 0 var(--color-base-100); }
      .pk-bar-value { font-variant-numeric: tabular-nums; font-weight: 600; text-align: end; white-space: nowrap; min-width: calc(var(--pk-vch, 0) * 1ch); }

      /* ── columns ── */
      .pk-cols-wrap { height: 100%; min-height: 0; display: flex; flex-direction: column; padding: 4px 10px 8px; gap: 6px; }
      .pk-cols {
        flex: 1 1 0; min-height: 0; display: grid; grid-template-columns: repeat(var(--n), minmax(0, 1fr));
        gap: clamp(2px, 1.6cqw, 10px); align-items: stretch;
      }
      .pk-col, .pk-col-in { min-width: 0; min-height: 0; height: 100%; }
      .pk-col-in { display: flex; flex-direction: column; gap: 4px; }
      .pk-col-plot { position: relative; flex: 1 1 0; min-height: 0; margin-top: 1.15rem; }
      .pk-col-stack {
        position: absolute; inset: auto 0 0 0; height: var(--v); display: flex; flex-direction: column;
        border-radius: 4px 4px 0 0; overflow: visible;
      }
      .pk-col-stack--over { border-top: 3px solid var(--color-error); }
      .pk-col-seg { flex: var(--s) 1 0; min-height: 0; background: var(--c); }
      .pk-col-seg:first-of-type { border-radius: 4px 4px 0 0; }
      .pk-col-seg + .pk-col-seg { box-shadow: 0 -1px 0 var(--color-base-100); }
      .pk-col-value {
        position: absolute; bottom: calc(100% + 2px); left: 50%; transform: translateX(-50%);
        font-size: .75rem; font-weight: 600; font-variant-numeric: tabular-nums; white-space: nowrap;
      }
      .pk-col-x {
        font-size: .7rem; text-align: center; white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
        color: var(--pk-muted);
      }
      .pk-x-short { display: none; }
      .pk-col--bad .pk-col-x, .pk-col--bad .pk-col-value { color: var(--pk-bad); font-weight: 600; }
      .pk-col--warn .pk-col-x, .pk-col--warn .pk-col-value { color: var(--pk-warn); font-weight: 600; }
      .pk-col--good .pk-col-x, .pk-col--good .pk-col-value { color: var(--pk-good); font-weight: 600; }
      .pk-col-in.pk-linked:hover .pk-col-x { text-decoration: underline; }
      .pk-cols--novalues .pk-col-value { display: none; }
      .pk-cols--novalues .pk-col-plot { margin-top: 2px; }

      /* ── line ── */
      .pk-line { height: 100%; min-height: 0; margin: 0; display: flex; flex-direction: column; padding: 4px 12px 8px; gap: 4px; }
      .pk-line-plot {
        position: relative; flex: 1 1 0; min-height: 0;
        background:
          linear-gradient(color-mix(in oklab, var(--color-base-content) 9%, transparent) 1px, transparent 1px) 0 0 / 100% 50%;
        border-bottom: 1px solid color-mix(in oklab, var(--color-base-content) 18%, transparent);
      }
      .pk-line-plot svg { position: absolute; inset: 0; width: 100%; height: 100%; overflow: visible; }
      .pk-line-top, .pk-line-bottom { position: absolute; inset-inline-start: 0; font-size: .65rem; color: var(--pk-muted); font-variant-numeric: tabular-nums; }
      .pk-line-top { top: 1px; }
      .pk-line-bottom { bottom: 1px; }
      .pk-line-x { display: grid; grid-template-columns: repeat(var(--n), minmax(0, 1fr)); font-size: .7rem; color: var(--pk-muted); text-align: center; }
      .pk-line-x li { overflow: hidden; white-space: nowrap; }

      /* ── legend ── */
      .pk-legend { display: flex; flex-wrap: wrap; gap: 2px 12px; font-size: .75rem; color: var(--pk-muted); min-width: 0; }
      .pk-legend--foot { flex: none; max-height: 2.4rem; overflow: hidden; }
      .pk-legend-item { display: inline-flex; align-items: center; gap: 5px; min-width: 0; }
      .pk-legend-item b { color: var(--color-base-content); font-weight: 650; font-variant-numeric: tabular-nums; }
      .pk-legend-swatch { width: 9px; height: 9px; border-radius: 2px; background: var(--c); flex: none; }
      .pk-legend-swatch--target { height: 0; border-top: 2px dashed var(--color-base-content); background: none; border-radius: 0; }

      /* ── rows ── */
      .pk-rows {
        height: 100%; min-height: 0; display: flex; flex-direction: column; flex-wrap: wrap; align-content: flex-start;
        overflow: hidden; column-gap: 100px; padding: 0 4px 4px;
      }
      .pk-row { width: 100%; flex: none; }
      .pk-row + .pk-row { border-top: 1px solid color-mix(in oklab, var(--color-base-content) 8%, transparent); }
      .pk-row-in { display: flex; flex-direction: column; gap: 1px; padding: clamp(6px, 1.6cqh, 10px) 8px; border-radius: 6px; font-size: clamp(.8125rem, 2.4cqh, .95rem); line-height: 1.3; }
      .pk-row-in.pk-linked:hover { background: color-mix(in oklab, var(--color-base-content) 5%, transparent); }
      .pk-row-main, .pk-row-sub { display: flex; align-items: center; justify-content: space-between; gap: .5rem; min-width: 0; }
      .pk-row-title { font-weight: 550; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      .pk-row-sub { font-size: .92em; color: var(--pk-muted); }
      .pk-row-detail { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      .pk-row-value { white-space: nowrap; font-variant-numeric: tabular-nums; font-weight: 500; }

      /* ── size rules: AFTER every base rule above, so they win (a container
         query adds no specificity; the panel found four of these dead when
         they came first) ── */
      @container pkw (max-height: 83px) { .pk-stat-label { -webkit-line-clamp: 1; white-space: nowrap; text-overflow: ellipsis; display: block; } }
      /* A long value that would shrink below a good size: its compact form,
         the full one still read aloud. */
      @container pkw (max-width: 279px) {
        .pk-stat--short { --pk-chars: var(--pk-short-chars); }
        .pk-stat--short .pk-stat-full { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); }
        .pk-stat--short .pk-stat-short { display: inline; }
        .pk-bar-row { grid-template-columns: minmax(0, 1fr) auto; grid-template-areas: "l v" "t t"; row-gap: 3px; }
        .pk-bar-label { grid-area: l; } .pk-bar-value { grid-area: v; } .pk-bar-track { grid-area: t; }
      }
      @container pkw (min-height: 84px) and (min-width: 130px) {
        .pk-stat { gap: .3rem; }
        .pk-stat-delta { display: flex; }
        .pk-stat-value { font-size: clamp(1rem, min(36cqh, calc(128cqw / var(--pk-chars))), 3.6rem); }
      }
      @container pkw (min-height: 150px) and (min-width: 190px) {
        .pk-stat--trend { justify-content: flex-start; padding-top: 12px; }
        .pk-stat-trend { display: block; margin-top: auto; }
        .pk-stat--trend .pk-stat-value { font-size: clamp(1rem, min(24cqh, calc(128cqw / var(--pk-chars))), 3.6rem); }
      }
      @container pkw (max-width: 679px) {
        .pk-x-full { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); }
        .pk-x-short { display: inline; }
      }
      @container pkw (max-width: 259px) { .pk-col-value { display: none; } .pk-col-plot { margin-top: 2px; } }
      @container pkw (max-width: 719px) {
        .pk-cols--many .pk-col-value { display: none; }
        .pk-cols--many .pk-col-plot { margin-top: 2px; }
      }
      .pk-cols--values .pk-col-value { display: block; }
      .pk-cols--values .pk-col-plot { margin-top: 1.15rem; }
      /* Narrow: every third label (the quarters), each free to overhang its
         slot, since its neighbours are hidden. */
      @container pkw (max-width: 399px) {
        .pk-col--minor .pk-col-x, .pk-line-x .pk-col--minor { visibility: hidden; }
        .pk-cols--many .pk-col-x, .pk-line-x li { overflow: visible; text-overflow: clip; }
      }
      @container pkw (max-width: 139px) { .pk-legend--foot { display: none; } }
      @container pkw (max-width: 119px) { .pk-line-x, .pk-col-x { display: none; } }
      /* Names before numbers: a legend stays down to a short box, the scale
         words go first. */
      @container pkw (max-height: 119px) { .pk-line-top, .pk-line-bottom { display: none; } }
      @container pkw (max-height: 79px) { .pk-line-legend, .pk-legend--foot { display: none; } }
      @container pkw (max-height: 119px) { .pk-legend--foot { max-height: 1.2rem; } }
      @container pkw (max-width: 199px) { .pk-row .badge { display: none; } }
      @container pkw (max-height: 59px) { .pk-progress-foot { display: none; } }
      /* Narrow: the label above the figure, which may wrap below its words. */
      @container pkw (max-width: 199px) {
        .pk-progress-head { flex-direction: column; align-items: flex-start; gap: 2px; }
        .pk-progress-label { max-width: 100%; }
        .pk-progress-words { white-space: normal; }
        .pk-progress-words b { font-size: clamp(.9rem, 18cqw, 1.6rem); }
        .pk-progress-foot > .truncate { display: none; }
      }
      @container pkw (max-height: 119px) { .pk-progress-foot > .truncate { display: none; } }
      @container pkw (max-width: 199px) and (max-height: 119px) { .pk-progress-label, .pk-progress-of { display: none; } }
    </style>
    """
  end
end
