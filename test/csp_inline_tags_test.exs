defmodule PhoenixKitDashboards.CSPInlineTagsTest do
  @moduledoc """
  The pages of this module work under a host Content-Security-Policy that allows inline code
  by nonce only (`script-src 'self' 'nonce-…'`): every inline `<style>` / `<script>` carries
  the nonce (`PhoenixKitDashboards.Web.CSP.nonce/1`), the Leaf editor, which renders its own,
  is given both nonces, there is no inline event handler (no nonce can cover an attribute),
  and the hook bundle builds neither.

  Source checks only; what a rendered editor carries is `PhoenixKitDashboards.Web.BuilderCSPTest`.

  Modelled on core's `test/phoenix_kit_web/csp_inline_tags_test.exs`.
  """
  use ExUnit.Case, async: true

  @doc_heredoc ~r/@(?:moduledoc|doc|typedoc|shortdoc)\s+(?:~[sS])?"""\n.*?\n\s*"""/s

  @bundle "priv/static/assets/phoenix_kit_dashboards.js"

  # The opening tag of a component that may render Leaf, up to its own `>`: a value in `{…}`
  # (braces nested) or in quotes may hold a `>`, and a render with an inner block must not
  # borrow the attributes of what is inside it.
  @component_tag ~r/<(?:\.live_component|(?:Leaf)?\.leaf_editor)(?![\w.])(?:(\{(?:[^{}]++|(?1))*+\})|"[^"]*+"|[^>{}"])*+>/

  # Every way a source names a Leaf render, to hold the pattern above to account.
  @leaf_mention ~r/\smodule=\{Leaf\}|<(?:Leaf)?\.leaf_editor(?![\w.])/

  # No exemptions: nothing this module renders is cached or the same for everyone.
  @tag_opening ~r/<(script|style)\b[^>]*>/s

  test "no inline <script> or <style> in lib/ is written without a nonce" do
    offenders =
      for path <- Path.wildcard("lib/**/*.{ex,heex}"),
          {opening, number} <- tag_openings(path),
          not String.contains?(opening, "src="),
          not (opening =~ "CSP.nonce("),
          do: "#{path}:#{number}"

    assert offenders == [],
           "inline tags without a nonce (use `PhoenixKitDashboards.Web.CSP.nonce/1`, " <>
             "see AGENTS.md):\n" <> Enum.join(offenders, "\n")
  end

  test "the scan sees the tags there are, with their nonce" do
    for {path, count} <- [
          {"lib/phoenix_kit_dashboards/web/builder_components.ex", 4},
          {"lib/phoenix_kit_dashboards/web/builder_live.ex", 1},
          {"lib/phoenix_kit_dashboards/widgets/note_widget.ex", 1}
        ] do
      openings = tag_openings(path)
      assert length(openings) == count, path

      for {opening, _line} <- openings do
        assert opening in [
                 "<style nonce={PhoenixKitDashboards.Web.CSP.nonce(:style)}>",
                 # The grid board's first-paint row fit (`fit_now_js/0`).
                 "<script nonce={PhoenixKitDashboards.Web.CSP.nonce(:script)}>"
               ]
      end
    end
  end

  # Leaf renders an inline `<style>` and `<script>` of its own, which the checks above cannot
  # see (they are in the dependency): each render of it hands over both nonces.
  test "every Leaf editor rendered in lib/ is given both nonces" do
    sources =
      for path <- Path.wildcard("lib/**/*.{ex,heex}"),
          do: {path, path |> File.read!() |> markup_source()}

    renders = for {path, source} <- sources, tag <- leaf_renders(source), do: {path, tag}

    mentions =
      Enum.sum(for {_path, source} <- sources, do: length(Regex.scan(@leaf_mention, source)))

    assert renders != [], "no Leaf render found: the pattern no longer matches the sources"
    assert length(renders) == mentions, "a Leaf render the pattern does not match"

    offenders = for {path, tag} <- renders, not both_nonces?(tag), do: path

    assert offenders == [],
           "Leaf without `script_nonce` and `style_nonce`: " <> inspect(offenders)
  end

  test "the Leaf pattern matches what it is meant to" do
    assert [_] = leaf_renders(~s(<.live_component\n  id="a"\n  module={Leaf}\n/>))
    assert [_] = leaf_renders(~s(<.leaf_editor id="a" />))
    assert [_] = leaf_renders(~s(<Leaf.leaf_editor id="a" />))
    assert [] = leaf_renders(~s(<.live_component module={Other} id="a" />))
    assert [] = leaf_renders(~s(<.live_component module={Other} />\n<p module={Leaf} />))

    # A `>` inside a value does not end the tag.
    assert [tag] =
             leaf_renders(~s|<.live_component a={fn x -> %{y: x} end} b=">" module={Leaf} />|)

    assert String.ends_with?(tag, "module={Leaf} />")
  end

  # A render with an inner block ends at its own `>`, whatever the elements inside carry.
  test "only the render's own attributes count" do
    nonces =
      "script_nonce={PhoenixKitDashboards.Web.CSP.nonce(:script)} " <>
        "style_nonce={PhoenixKitDashboards.Web.CSP.nonce(:style)}"

    block = "<.live_component module={Leaf}>\n  <x #{nonces} />\n</.live_component>"

    assert [tag] = leaf_renders(block)
    refute both_nonces?(tag)
    assert [tag] = leaf_renders("<.live_component module={Leaf} #{nonces}>x</.live_component>")
    assert both_nonces?(tag)

    # A different attribute on the same line cannot supply the editor's nonce.
    misplaced = String.replace(nonces, "script_nonce={", "script_nonce={nil} other={")
    refute both_nonces?("<.live_component module={Leaf} #{misplaced} />")
  end

  defp leaf_renders(source) do
    for [tag | _] <- Regex.scan(@component_tag, source),
        tag =~ "leaf_editor" or tag =~ ~r/\smodule=\{Leaf\}/,
        do: tag
  end

  defp both_nonces?(tag) do
    tag =~ ~r/\sscript_nonce=\{\s*PhoenixKitDashboards\.Web\.CSP\.nonce\(:script\)/ and
      tag =~ ~r/\sstyle_nonce=\{\s*PhoenixKitDashboards\.Web\.CSP\.nonce\(:style\)/
  end

  # A view embedded with `live_render/3` is a process of its own and skips the live session's
  # `on_mount`: it restores the nonces from its session itself.
  test "every view on bare Phoenix.LiveView restores the nonces of its embed session" do
    plain =
      for path <- Path.wildcard("lib/**/*.ex"),
          source = File.read!(path),
          source =~ ~r/^\s*use Phoenix\.LiveView\b/m,
          do: {path, source}

    assert length(plain) == 2

    for {path, source} <- plain do
      assert source =~ ~r/^\s*on_mount\(?\s*PhoenixKitDashboards\.Web\.CSP\b/m, path
    end
  end

  # `nonce={…}` is HEEx. In a plain string it is rendered as written, a literal attribute
  # the browser cannot match.
  test "a `nonce={…}` attribute in an .ex file sits inside a ~H template" do
    offenders =
      for path <- Path.wildcard("lib/**/*.ex"),
          lines = path |> File.read!() |> code_lines(),
          {line, number} <- lines,
          line =~ "nonce={PhoenixKitDashboards.Web.CSP",
          not in_heex?(lines, number),
          do: "#{path}:#{number}"

    assert offenders == [], Enum.join(offenders, "\n")
  end

  # The nearest heredoc opener above the line is a `~H`.
  defp in_heex?(lines, number) do
    lines
    |> Enum.take(number - 1)
    |> Enum.reverse()
    |> Enum.find(fn {line, _} -> line =~ ~s(""") end)
    |> case do
      {opener, _} -> opener =~ ~s(~H""")
      nil -> false
    end
  end

  # `onclick="…"`, `onclick='…'`, `onclick={…}`, and the same with spaces around `=` for the
  # events a browser knows (a bare `on\w+ =` would also match Elixir like `only = "x"`).
  @events ~w(click dblclick change input submit reset invalid select focus blur focusin focusout
             keydown keyup keypress load error scroll wheel resize toggle contextmenu copy cut
             paste drop) ++
            ~w(mousedown mouseup mouseover mouseout mousemove mouseenter mouseleave) ++
            ~w(touchstart touchend touchmove pointerdown pointerup pointermove) ++
            ~w(dragstart dragend dragover dragenter dragleave animationend transitionend)
  @handler Regex.compile!("\\son[a-z]+=[\"'{]|\\son(?:#{Enum.join(@events, "|")})\\s*=\\s*[\"'{]")
  @js_url ~r/\b(?:href|src|action|formaction)\s*=\s*["'{]\s*["']?\s*javascript:/i

  test "no markup in lib/ carries an inline event handler" do
    offenders =
      for path <- Path.wildcard("lib/**/*.{ex,heex}"),
          {line, number} <- path |> File.read!() |> code_lines(),
          not (line =~ ~r/^\s*(#|iex>|\.\.\.>)/),
          line =~ @handler or line =~ @js_url,
          do: "#{path}:#{number}"

    assert offenders == [],
           "inline handlers (no nonce covers them; use a `phx-` binding or a hook in " <>
             "phoenix_kit_dashboards.js):\n" <>
             Enum.join(offenders, "\n")
  end

  test "the handler pattern matches what it is meant to" do
    assert ~s[<ul onclick="x()">] =~ @handler
    assert ~s(<div onclick={@x}>) =~ @handler
    assert ~s(<img onerror = 'x'>) =~ @handler
    assert ~s[<a href="javascript:void(0)">] =~ @js_url
    refute ~s(<button phx-hook="DashboardVisibility" phx-click="go">) =~ @handler
    refute ~s(only = "x") =~ @handler
  end

  test "the bundle builds no markup with an inline event handler" do
    offenders =
      for {line, number} <- bundle_lines(),
          line =~ ~r/\son[a-z]+=\\?["']/ or line =~ ~r/javascript:/i,
          do: "#{@bundle}:#{number}"

    assert offenders == [], Enum.join(offenders, "\n")
  end

  # A `<style>` / `<script>` the bundle creates is checked against the page's policy like any
  # other: it is stamped with the page's nonce (core's `PhoenixKitInternals.adoptStyle`, when
  # there) before it is inserted, and never written as a string for `innerHTML`. There is none
  # today. No `eval` either: `script-src` without 'unsafe-eval' blocks it.
  test "the bundle creates no unstamped <style>/<script>, and evaluates no strings" do
    lines = bundle_lines()

    offenders =
      for {{line, number}, index} <- Enum.with_index(lines),
          next = lines |> Enum.slice(index + 1, 4) |> Enum.map(&elem(&1, 0)),
          problem = bundle_problem(line, next),
          do: "#{@bundle}:#{number} #{problem}"

    assert offenders == [], Enum.join(offenders, "\n")
  end

  defp bundle_problem(line, next_lines) do
    cond do
      line =~ ~r/createElement\(["'](?:style|script)["']\)/ and
          not Enum.any?(next_lines, &(&1 =~ "adoptStyle")) ->
        "creates a <style>/<script> that is not stamped in the next lines"

      line =~ ~r/["'`]<(?:style|script)\b/ ->
        "builds a <style>/<script> tag as a string"

      line =~ ~r/\beval\(|new Function\(/ ->
        "evaluates a string"

      true ->
        nil
    end
  end

  # The bundle's lines without its comment lines.
  defp bundle_lines do
    @bundle
    |> File.read!()
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.reject(fn {line, _} -> line =~ ~r{^\s*(//|\*)} end)
  end

  test "the bundle is the only JavaScript the module ships" do
    assert Path.wildcard("{lib,priv}/**/*.{js,ts}") == [@bundle]
  end

  # Every opening `<script …>` / `<style …>` of the file with the line it starts on.
  defp tag_openings(path) do
    source = path |> File.read!() |> markup_source()

    for [{start, length}] <- Regex.scan(@tag_opening, source, return: :index, capture: :first) do
      line = source |> binary_part(0, start) |> String.split("\n") |> length()
      {binary_part(source, start, length), line}
    end
  end

  # The source with what is not markup blanked, line numbers kept: documentation, HEEx
  # comments and Elixir comment lines (a tag there is prose).
  defp markup_source(source) do
    blank = fn text -> String.replace(text, ~r/[^\n]/, "") end

    source
    |> then(&Regex.replace(@doc_heredoc, &1, blank))
    |> then(&Regex.replace(~r/<%!--.*?--%>/s, &1, blank))
    |> then(&Regex.replace(~r/^[ \t]*#[^\n]*$/m, &1, ""))
  end

  defp code_lines(source) do
    @doc_heredoc
    |> Regex.replace(source, fn doc -> String.replace(doc, ~r/[^\n]/, "") end)
    |> String.split("\n")
    |> Enum.with_index(1)
  end
end
