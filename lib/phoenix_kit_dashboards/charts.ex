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
    * `bars/1` — horizontal bars, one per category, optionally split into
      segments; long lists show whole rows only.
    * `columns/1` — vertical columns over time or buckets, optionally
      stacked, with a legend.
    * `line/1` — one or two series over time, the latest values in words.
    * `rows/1` — a list of records: title, detail, badge, value, link.

  **How they are drawn** (the panel's design review, 2026-12-21): bars and
  columns are HTML (real text, real links, readable in any box); SVG is used
  only for a line's geometry, stretched to the box with no text inside it —
  every label is HTML. Lengths travel as `--v` custom properties in `style`
  attributes, which a nonce-only CSP allows (`style-src-attr`, core's CSP
  guide), and no JavaScript is involved.

  The caller passes **numbers for geometry and strings for display**
  (`PhoenixKitDashboards.Format` makes the strings), so a component never
  guesses a currency or a language. Colours are theme names
  (`"primary"`, `"success"`, `"warning"`, `"error"`, `"info"`, `"secondary"`,
  `"accent"`, `"neutral"`), so light and dark both work.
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

  `delta` is the change against the comparison (a number; 0 is "no
  change"), `better` which way is good (`:up`, `:down`, or `:none` for a
  figure where more is neither good nor bad, shown in the plain text
  colour), `delta_text` its words ("5 more than last month"). With no
  delta, `note` takes the line instead ("Comparison from 18 Jan"), so tiles
  side by side keep one height. `tone` colours the number itself (`:bad` for
  an overdue count above zero). `trend` is a list of numbers, oldest first,
  drawn as a small line when the box is tall enough.
  """
  attr(:label, :string, required: true)
  attr(:value, :string, required: true)
  attr(:short, :string, default: nil, doc: "a compact value (\"€1.6M\") for a narrow box")
  attr(:delta, :any, default: nil)
  attr(:better, :atom, default: :up, values: [:up, :down, :none])
  attr(:delta_text, :string, default: nil)
  attr(:note, :string, default: nil)
  attr(:tone, :atom, default: nil, values: [nil, :good, :bad])
  attr(:trend, :list, default: nil)
  attr(:href, :string, default: nil)

  def stat(assigns) do
    assigns =
      assign(assigns,
        chars: max(String.length(assigns.value), 3),
        short_chars: max(String.length(assigns.short || ""), 3),
        mood: mood(assigns.delta, assigns.better)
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
      <svg :if={@trend} class="pk-stat-trend" viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true">
        <path class="pk-line-area" d={area_path(@trend, nil, :edge)} />
        <polyline class="pk-line-stroke" points={points(@trend, nil, :edge)} />
      </svg>
    </div>
    """
  end

  defp mood(nil, _better), do: :none
  defp mood(0, _better), do: :flat
  defp mood(_delta, :none), do: :plain
  defp mood(delta, :up), do: if(delta > 0, do: :good, else: :bad)
  defp mood(delta, :down), do: if(delta < 0, do: :good, else: :bad)

  # ── bars ──────────────────────────────────────────────────────────────

  @doc """
  Horizontal bars. Each item: `%{key, label, value, display}` and optionally
  `href`, `color` (a theme name) or `segments` (`[%{value, color, label}]`,
  splitting the bar; their sum is the bar's length). Bars are scaled to the
  largest `value` (or `max`). Rows that do not fit the box are left out
  whole, never cut; the widget's footer link leads to the rest.
  """
  attr(:items, :list, required: true)
  attr(:max, :any, default: nil)
  attr(:legend, :list, default: [], doc: "[{label, color}] for segmented bars")
  attr(:label, :string, default: nil, doc: "what the bars show, for screen readers")

  def bars(assigns) do
    max = assigns.max || assigns.items |> Enum.map(&(&1.value || 0)) |> Enum.max(fn -> 0 end)
    assigns = assign(assigns, scale: max(max, 1))

    ~H"""
    <div class="pk-bars-wrap">
      <ul class="pk-bars" aria-label={@label}>
        <li :for={item <- @items} class="pk-bar">
          <.maybe_link href={item[:href]} class="pk-bar-row">
            <span class="pk-bar-label" title={item.label}>{item.label}</span>
            <span class="pk-bar-track">
              <%= if item[:segments] do %>
                <span
                  :for={seg <- item.segments}
                  :if={seg.value > 0}
                  class="pk-bar-fill"
                  style={"--v: #{pct(seg.value, @scale)}%; --c: #{color(seg[:color])}"}
                  title={seg[:label]}
                >
                </span>
              <% else %>
                <span
                  class="pk-bar-fill"
                  style={"--v: #{pct(item.value, @scale)}%; --c: #{color(item[:color] || "primary")}"}
                >
                </span>
              <% end %>
            </span>
            <span class="pk-bar-value">{item.display}</span>
          </.maybe_link>
        </li>
      </ul>
      <.legend :if={@legend != []} entries={@legend} />
    </div>
    """
  end

  # ── columns ───────────────────────────────────────────────────────────

  @doc """
  Vertical columns. Each item: `%{key, label, segments: [%{value, color,
  label}], display}` (one segment for a plain column) and optionally `href`,
  `minor: true` (its axis label is left out when the box is narrow — e.g.
  every month but the quarters), `short` (an axis label for a narrow box:
  "4 Jan" for "w/c 4 Jan") and `tone: :bad` (an "overdue" column).
  Columns are scaled to the largest total.
  """
  attr(:items, :list, required: true)
  attr(:legend, :list, default: [])
  attr(:label, :string, default: nil)

  def columns(assigns) do
    totals = Enum.map(assigns.items, fn i -> i.segments |> Enum.map(& &1.value) |> Enum.sum() end)

    assigns =
      assign(assigns,
        scale: max(Enum.max(totals, fn -> 0 end), 1),
        many?: length(assigns.items) > 8
      )

    ~H"""
    <div class={["pk-cols-wrap", @many? && "pk-cols--many"]}>
      <ol class="pk-cols" aria-label={@label} style={"--n: #{max(length(@items), 1)}"}>
        <li
          :for={item <- @items}
          class={["pk-col", item[:minor] && "pk-col--minor", item[:tone] == :bad && "pk-col--bad"]}
        >
          <.maybe_link href={item[:href]} class="pk-col-in">
            <span class="pk-col-plot">
              <span class="pk-col-stack" style={"--v: #{pct(total(item), @scale)}%"}>
                <span class="pk-col-value">{item[:display]}</span>
                <span
                  :for={seg <- Enum.reverse(item.segments)}
                  :if={seg.value > 0}
                  class="pk-col-seg"
                  style={"--s: #{seg.value}; --c: #{color(seg[:color])}"}
                  title={seg[:label] && "#{seg.label}: #{seg.value}"}
                >
                </span>
              </span>
            </span>
            <span class="pk-col-x" title={item.label}>
              <span class={item[:short] && "pk-x-full"}>{item.label}</span>
              <span :if={item[:short]} class="pk-x-short" aria-hidden="true">{item.short}</span>
            </span>
          </.maybe_link>
        </li>
      </ol>
      <.legend :if={@legend != []} entries={@legend} />
    </div>
    """
  end

  defp total(item), do: item.segments |> Enum.map(& &1.value) |> Enum.sum()

  # ── line ──────────────────────────────────────────────────────────────

  @doc """
  One or two series over the same steps. `series`: `[%{label, color,
  values, display}]` — `display` is the words for its latest value, always
  shown in the legend. `x`: one label per step (`%{label, minor}`); minor
  labels drop out when narrow. `top` is the words for the scale's top line.
  A table of the values is there for screen readers.
  """
  attr(:series, :list, required: true)
  attr(:x, :list, required: true)
  attr(:top, :string, default: nil)
  attr(:label, :string, default: nil)

  def line(assigns) do
    max = assigns.series |> Enum.flat_map(& &1.values) |> Enum.max(fn -> 0 end)
    assigns = assign(assigns, scale: nice_max(max))

    ~H"""
    <figure class="pk-line" aria-label={@label}>
      <figcaption class="pk-legend pk-line-legend">
        <span :for={s <- @series} class="pk-legend-item">
          <span class="pk-legend-swatch" style={"--c: #{color(s.color)}"}></span>
          <span class="truncate">{s.label}</span>
          <b :if={s[:display]}>{s.display}</b>
        </span>
      </figcaption>
      <div class="pk-line-plot" style={"--n: #{max(length(@x), 1)}"}>
        <span :if={@top} class="pk-line-top">{@top}</span>
        <svg viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true">
          <g :for={{s, i} <- Enum.with_index(@series)} style={"--c: #{color(s.color)}"}>
            <path :if={i == 0} class="pk-line-area" d={area_path(s.values, @scale)} />
            <polyline class="pk-line-stroke" points={points(s.values, @scale)} />
          </g>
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
          <td :for={v <- s.values}>{v}</td>
        </tr>
      </table>
    </figure>
    """
  end

  # ── rows ──────────────────────────────────────────────────────────────

  @doc """
  A list of records. Each item: `%{key, title}` and optionally `detail`
  (a second, quieter line), `badge` (`{label, "badge-success"}`), `value`
  (words at the end, e.g. "3 days late"), `tone` (`:bad` / `:warn` colours
  the value) and `href`. Whole rows only.
  """
  attr(:items, :list, required: true)
  attr(:label, :string, default: nil)

  def rows(assigns) do
    ~H"""
    <ul class="pk-rows" aria-label={@label}>
      <li :for={item <- @items} class="pk-row">
        <.maybe_link href={item[:href]} class="pk-row-in">
          <span class="pk-row-main">
            <span class="pk-row-title">{item.title}</span>
            <span :if={item[:badge]} class={["badge badge-sm shrink-0", elem(item.badge, 1)]}>
              {elem(item.badge, 0)}
            </span>
          </span>
          <span :if={item[:detail] || item[:value]} class="pk-row-sub">
            <span class="pk-row-detail">{item[:detail]}</span>
            <span :if={item[:value]} class={["pk-row-value", item[:tone] && "pk-tone--#{item.tone}"]}>
              {item.value}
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
      <span :for={{label, c} <- @entries} class="pk-legend-item">
        <span class="pk-legend-swatch" style={"--c: #{color(c)}"}></span>
        <span class="truncate">{label}</span>
      </span>
    </div>
    """
  end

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

  @doc false
  def pct(nil, _scale), do: 0
  def pct(v, scale) when v <= 0 or scale <= 0, do: 0
  def pct(v, scale), do: Float.round(max(v / scale * 100, 1.5), 2)

  # A scale top that reads well: 1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6 or 8 times
  # a power of ten — close enough above the data that a line uses the height.
  @doc false
  def nice_max(v) when v <= 0, do: 1

  def nice_max(v) do
    mag = :math.pow(10, Float.floor(:math.log10(v)))
    step = Enum.find([1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10], &(&1 * mag >= v))
    if step * mag == trunc(step * mag), do: trunc(step * mag), else: step * mag
  end

  # Points centred in n equal steps, so they sit over HTML labels laid out
  # in n equal columns.
  @doc false
  #
  # `align`: `:slot` puts each point in the middle of its own slot, over a
  # label (the line chart); `:edge` runs from the very left to the very
  # right (a figure's trend, flush with the text above it).
  def points(values, scale \\ nil, align \\ :slot) do
    scale = scale || nice_max(Enum.max(values, fn -> 0 end))

    values
    |> Enum.with_index()
    |> Enum.map_join(" ", fn {v, i} ->
      "#{x_at(i, length(values), align)},#{Float.round(100 - (v || 0) / scale * 100, 2)}"
    end)
  end

  defp x_at(_i, 1, :edge), do: 50.0
  defp x_at(i, n, :edge), do: Float.round(i / (n - 1) * 100, 2)
  defp x_at(i, n, :slot), do: Float.round((i + 0.5) / max(n, 1) * 100, 2)

  defp area_path(values, scale, align \\ :slot)
  defp area_path([], _scale, _align), do: ""

  defp area_path(values, scale, align) do
    n = length(values)
    first_x = x_at(0, n, align)
    last_x = x_at(n - 1, n, align)

    "M#{first_x},100 L" <>
      String.replace(points(values, scale, align), " ", " L") <> " L#{last_x},100 Z"
  end

  # ── CSS ───────────────────────────────────────────────────────────────

  @doc false
  def styles(assigns) do
    ~H"""
    <style nonce={PhoenixKitDashboards.Web.CSP.nonce(:style)}>
      .pk-stat, .pk-bars-wrap, .pk-cols-wrap, .pk-line, .pk-rows { --pk-muted: color-mix(in oklab, var(--color-base-content) 62%, transparent); }
      .pk-linked { color: inherit; text-decoration: none; }

      /* ── stat ── */
      .pk-stat {
        height: 100%; min-height: 0; display: flex; flex-direction: column; justify-content: center;
        gap: .2rem; padding: 6px 14px; line-height: 1.1; color: var(--color-base-content);
      }
      .pk-stat-label {
        font-size: clamp(.7rem, 10cqh, .9rem); font-weight: 500; color: var(--pk-muted); line-height: 1.2;
        overflow: hidden; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2;
      }
      @container pkw (max-height: 83px) { .pk-stat-label { -webkit-line-clamp: 1; white-space: nowrap; text-overflow: ellipsis; display: block; } }
      .pk-stat-value {
        font-weight: 650; letter-spacing: -.02em; line-height: 1; white-space: nowrap;
        font-variant-numeric: tabular-nums lining-nums;
        font-size: clamp(1rem, min(46cqh, calc(128cqw / var(--pk-chars))), 3.6rem);
      }
      a.pk-stat-value:hover { text-decoration: underline; }
      .pk-stat-short { display: none; }
      /* A long value that would shrink below a good size: its compact form. */
      @container pkw (max-width: 279px) {
        .pk-stat--short { --pk-chars: var(--pk-short-chars); }
        .pk-stat--short .pk-stat-full { display: none; }
        .pk-stat--short .pk-stat-short { display: inline; }
      }
      .pk-stat-words { min-width: 0; overflow: hidden; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-height: 1.2; }
      .pk-stat--bad .pk-stat-value { color: var(--color-error); }
      .pk-stat--good .pk-stat-value { color: var(--color-success); }
      .pk-stat-delta {
        display: none; align-items: center; gap: .3rem; min-width: 0;
        font-size: clamp(.7rem, 8.5cqh, .875rem); font-weight: 500; color: var(--pk-muted);
      }
      .pk-stat-arrow { width: .7em; height: .7em; flex: none; fill: currentColor; align-self: flex-start; margin-top: .3em; }
      .pk-stat-delta--good { color: var(--color-success); }
      .pk-stat-delta--bad { color: var(--color-error); }
      .pk-stat-delta--plain, .pk-stat-delta--flat { color: color-mix(in oklab, var(--color-base-content) 78%, transparent); }
      .pk-stat-note { font-weight: 400; color: color-mix(in oklab, var(--color-base-content) 48%, transparent); }
      .pk-stat-trend { display: none; width: 100%; min-height: 0; flex: 1 1 0; max-height: 40%; overflow: visible; --c: var(--color-primary); }
      @container pkw (min-height: 84px) and (min-width: 130px) {
        .pk-stat { gap: .3rem; }
        .pk-stat-delta { display: flex; }
        .pk-stat-value { font-size: clamp(1rem, min(36cqh, calc(128cqw / var(--pk-chars))), 3.6rem); }
      }
      @container pkw (min-height: 150px) and (min-width: 200px) {
        .pk-stat--trend { justify-content: flex-start; padding-top: 12px; }
        .pk-stat-trend { display: block; margin-top: auto; }
        .pk-stat--trend .pk-stat-value { font-size: clamp(1rem, min(24cqh, calc(128cqw / var(--pk-chars))), 3.6rem); }
      }

      /* ── lines (shared by stat trends and line/1) ── */
      .pk-line-stroke { fill: none; stroke: var(--c, var(--color-primary)); stroke-width: 2; vector-effect: non-scaling-stroke; stroke-linejoin: round; stroke-linecap: round; }
      .pk-line-area { fill: color-mix(in oklab, var(--c, var(--color-primary)) 14%, transparent); stroke: none; }

      /* ── bars ── */
      .pk-bars-wrap { height: 100%; min-height: 0; display: flex; flex-direction: column; padding: 4px 12px 8px; gap: 6px; }
      .pk-bars {
        flex: 1 1 0; min-height: 0; display: flex; flex-direction: column; flex-wrap: wrap;
        align-content: flex-start; overflow: hidden; row-gap: clamp(4px, 2.5cqh, 10px); column-gap: 100px;
      }
      .pk-bar { width: 100%; flex: none; }
      .pk-bar-row {
        display: grid; grid-template-columns: minmax(0, 34%) minmax(0, 1fr) auto; align-items: center;
        column-gap: .6rem; font-size: .8125rem; line-height: 1.25; min-height: 1.4rem;
      }
      .pk-bar-row.pk-linked:hover .pk-bar-label { text-decoration: underline; }
      .pk-bar-label { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; color: color-mix(in oklab, var(--color-base-content) 82%, transparent); }
      .pk-bar-track {
        display: flex; height: clamp(8px, 3.2cqh, 14px); border-radius: 999px; overflow: hidden;
        background: color-mix(in oklab, var(--color-base-content) 7%, transparent);
      }
      .pk-bar-fill { width: var(--v); background: var(--c); flex: none; }
      .pk-bar-fill + .pk-bar-fill { box-shadow: -1px 0 0 var(--color-base-100); }
      .pk-bar-value { font-variant-numeric: tabular-nums; font-weight: 600; text-align: right; white-space: nowrap; }
      /* Narrow: the label above its bar. */
      @container pkw (max-width: 279px) {
        .pk-bar-row { grid-template-columns: minmax(0, 1fr) auto; grid-template-areas: "l v" "t t"; row-gap: 3px; }
        .pk-bar-label { grid-area: l; } .pk-bar-value { grid-area: v; } .pk-bar-track { grid-area: t; }
      }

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
      .pk-col-seg { flex: var(--s) 1 0; min-height: 2px; background: var(--c); }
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
      @container pkw (max-width: 479px) { .pk-x-full { display: none; } .pk-x-short { display: inline; } }
      .pk-col--bad .pk-col-x, .pk-col--bad .pk-col-value { color: var(--color-error); font-weight: 600; }
      .pk-col-in.pk-linked:hover .pk-col-x { text-decoration: underline; }
      @container pkw (max-width: 259px) { .pk-col-value { display: none; } .pk-col-plot { margin-top: 2px; } }
      @container pkw (max-width: 519px) {
        .pk-cols--many .pk-col-value { display: none; }
        .pk-cols--many .pk-col-plot { margin-top: 2px; }
      }
      /* Narrow: every third label (the quarters), each free to overhang its
         slot, since its neighbours are hidden. */
      @container pkw (max-width: 399px) {
        .pk-col--minor .pk-col-x, .pk-line-x .pk-col--minor { visibility: hidden; }
        .pk-cols--many .pk-col-x, .pk-line-x li { overflow: visible; text-overflow: clip; }
      }
      @container pkw (max-width: 119px) { .pk-line-x, .pk-cols--many .pk-col-x { display: none; } }

      /* ── line ── */
      .pk-line { height: 100%; min-height: 0; margin: 0; display: flex; flex-direction: column; padding: 4px 12px 8px; gap: 4px; }
      .pk-line-plot {
        position: relative; flex: 1 1 0; min-height: 0;
        background:
          linear-gradient(color-mix(in oklab, var(--color-base-content) 9%, transparent) 1px, transparent 1px) 0 0 / 100% 50%;
        border-bottom: 1px solid color-mix(in oklab, var(--color-base-content) 18%, transparent);
      }
      .pk-line-plot svg { position: absolute; inset: 0; width: 100%; height: 100%; overflow: visible; }
      .pk-line-top { position: absolute; top: 1px; left: 0; font-size: .65rem; color: var(--pk-muted); font-variant-numeric: tabular-nums; }
      .pk-line-x { display: grid; grid-template-columns: repeat(var(--n), minmax(0, 1fr)); font-size: .7rem; color: var(--pk-muted); text-align: center; }
      .pk-line-x li { overflow: hidden; white-space: nowrap; }
      @container pkw (max-height: 119px) { .pk-line-legend, .pk-line-top { display: none; } }

      /* ── legend ── */
      .pk-legend { display: flex; flex-wrap: wrap; gap: 2px 12px; font-size: .75rem; color: var(--pk-muted); min-width: 0; }
      .pk-legend--foot { flex: none; max-height: 2.4rem; overflow: hidden; }
      .pk-legend-item { display: inline-flex; align-items: center; gap: 5px; min-width: 0; }
      .pk-legend-item b { color: var(--color-base-content); font-weight: 650; font-variant-numeric: tabular-nums; }
      .pk-legend-swatch { width: 9px; height: 9px; border-radius: 2px; background: var(--c); flex: none; }
      @container pkw (max-height: 129px) { .pk-legend--foot { display: none; } }

      /* ── rows ── */
      .pk-rows {
        height: 100%; min-height: 0; display: flex; flex-direction: column; flex-wrap: wrap; align-content: flex-start;
        overflow: hidden; column-gap: 100px; padding: 0 4px 4px;
      }
      .pk-row { width: 100%; flex: none; }
      .pk-row + .pk-row { border-top: 1px solid color-mix(in oklab, var(--color-base-content) 8%, transparent); }
      .pk-row-in { display: flex; flex-direction: column; gap: 1px; padding: 6px 8px; border-radius: 6px; font-size: .8125rem; line-height: 1.3; }
      .pk-row-in.pk-linked:hover { background: color-mix(in oklab, var(--color-base-content) 5%, transparent); }
      .pk-row-main, .pk-row-sub { display: flex; align-items: center; justify-content: space-between; gap: .5rem; min-width: 0; }
      .pk-row-title { font-weight: 550; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      .pk-row-sub { font-size: .75rem; color: var(--pk-muted); }
      .pk-row-detail { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      .pk-row-value { white-space: nowrap; font-variant-numeric: tabular-nums; font-weight: 500; }
      .pk-tone--bad { color: var(--color-error); }
      .pk-tone--warn { color: var(--color-warning); }
      @container pkw (max-width: 199px) { .pk-row .badge { display: none; } }
    </style>
    """
  end
end
