defmodule PhoenixKitDashboards.Format do
  @moduledoc """
  Numbers as a widget shows them, in the viewer's language: whole numbers
  with the language's grouping, money in whole units with the currency where
  the language puts it, and compact forms for a small box (`1.2k`, `1,2 tuh`).
  Pure functions; the language defaults to the current gettext locale of
  `PhoenixKitDashboards.Gettext`.

  Only what dashboards need, deliberately: no currency other than the euro's
  placement rules (any ISO code is printed, the symbol is known for EUR, USD
  and GBP), no decimals in money (an overview reads whole euros).
  """

  @nbsp "\u00A0"

  @doc ~s{The base language of a locale (`"et-EE"` → `"et"`).}
  def lang(locale \\ nil) do
    (locale || Gettext.get_locale(PhoenixKitDashboards.Gettext))
    |> to_string()
    |> String.split(["-", "_"])
    |> hd()
    |> String.downcase()
  end

  @doc """
  A number with the language's grouping and decimal mark.

      iex> PhoenixKitDashboards.Format.number(12345, "en")
      "12,345"
      iex> PhoenixKitDashboards.Format.number(12345.5, "et", 1)
      "12\u00A0345,5"
  """
  def number(n, locale \\ nil, decimals \\ 0)
  def number(nil, _locale, _decimals), do: ""

  def number(n, locale, decimals) do
    {group, mark} = separators(lang(locale))
    sign = if n < 0, do: "−", else: ""
    abs = abs(n)

    {int, frac} =
      if decimals > 0 do
        [i, f] = :erlang.float_to_binary(abs / 1, decimals: decimals) |> String.split(".")
        {String.to_integer(i), f}
      else
        {round(abs), nil}
      end

    grouped =
      int
      |> Integer.to_string()
      |> String.reverse()
      |> String.graphemes()
      |> Enum.chunk_every(3)
      |> Enum.map_join(group, &Enum.join/1)
      |> String.reverse()

    sign <> grouped <> if(frac, do: mark <> frac, else: "")
  end

  @doc """
  Money from minor units (cents; yen and the like have none), in whole units: `€12,345` in English, `12 345 €` in
  Estonian and Russian.
  """
  def money(cents, locale \\ nil, currency \\ "EUR")
  def money(nil, _locale, _currency), do: ""

  def money(cents, locale, currency) do
    amount = number(round(cents / minor(currency)), locale)
    place(amount, locale, currency)
  end

  @doc """
  A short form for a small box: `950`, `1.2k`, `48k`, `3.4M` in English,
  `1,2 tuh`, `3,4 mln`, `1,2 mld` in Estonian, `1,2 тыс.`, `3,4 млн` in Russian.
  """
  def compact(n, locale \\ nil)
  def compact(nil, _locale), do: ""

  def compact(n, locale) do
    l = lang(locale)
    abs = abs(n)

    # Each step is chosen by the value as it will be ROUNDED, so 999,600 is
    # "1M", not "1,000k".
    cond do
      round(abs) < 1000 -> number(n, locale)
      abs < 9_950 -> number(n / 1000, locale, 1) |> trim_zero(l) |> suffix(:k, l)
      abs < 999_500 -> number(round(n / 1000), locale) |> suffix(:k, l)
      abs < 9_950_000 -> number(n / 1_000_000, locale, 1) |> trim_zero(l) |> suffix(:m, l)
      abs < 999_500_000 -> number(round(n / 1_000_000), locale) |> suffix(:m, l)
      abs < 9_950_000_000 -> number(n / 1_000_000_000, locale, 1) |> trim_zero(l) |> suffix(:b, l)
      true -> number(round(n / 1_000_000_000), locale) |> suffix(:b, l)
    end
  end

  @doc "Compact money from cents (`€48k`, `48 tuh €`)."
  def compact_money(cents, locale \\ nil, currency \\ "EUR")
  def compact_money(nil, _locale, _currency), do: ""

  def compact_money(cents, locale, currency),
    do: place(compact(round(cents / minor(currency)), locale), locale, currency)

  # ── internals ───────────────────────────────────────────────────────

  defp separators("en"), do: {",", "."}
  defp separators(_), do: {@nbsp, ","}

  defp suffix(s, :k, "en"), do: s <> "k"
  defp suffix(s, :m, "en"), do: s <> "M"
  defp suffix(s, :k, "et"), do: s <> @nbsp <> "tuh"
  defp suffix(s, :m, "et"), do: s <> @nbsp <> "mln"
  defp suffix(s, :k, "ru"), do: s <> @nbsp <> "тыс."
  defp suffix(s, :m, "ru"), do: s <> @nbsp <> "млн"
  defp suffix(s, :b, "en"), do: s <> "B"
  defp suffix(s, :b, "et"), do: s <> @nbsp <> "mld"
  defp suffix(s, :b, "ru"), do: s <> @nbsp <> "млрд"
  defp suffix(s, :b, _), do: s <> "B"
  defp suffix(s, :k, _), do: s <> "k"
  defp suffix(s, :m, _), do: s <> "M"

  defp trim_zero(s, l) do
    {_g, mark} = separators(l)
    String.replace_suffix(s, mark <> "0", "")
  end

  defp place(amount, locale, currency) do
    symbol = symbol(currency)

    case lang(locale) do
      "en" ->
        if String.starts_with?(amount, "−"),
          do: "−" <> symbol <> String.trim_leading(amount, "−"),
          else: symbol <> amount

      _ ->
        amount <> @nbsp <> symbol
    end
  end

  # Minor units per whole unit: 100 for most currencies, 1 for those with
  # none (the amount arrives in minor units either way).
  @no_minor ~w(JPY KRW ISK CLP VND XOF XAF)
  defp minor(code) when code in @no_minor, do: 1
  defp minor(_), do: 100

  defp symbol("EUR"), do: "€"
  defp symbol("USD"), do: "$"
  defp symbol("GBP"), do: "£"
  defp symbol(code), do: to_string(code)
end
