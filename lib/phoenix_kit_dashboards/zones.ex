defmodule PhoenixKitDashboards.Zones do
  @moduledoc """
  Time zones for widgets that show a time (the clock first; `live_time/1` in
  `PhoenixKitDashboards.Components` for any widget).

  The BROWSER resolves zones: it carries the whole IANA database, daylight
  saving included, so a city zone works everywhere without the server having
  a time zone database. The server only needs to know what a stored value
  means (`resolve/1`) and what to offer (`options/0`).

  Stored values, all kept as they are (no migration):

    * `"local"` — the viewer's own zone, as their browser reports it. The
      default for a new clock.
    * `"UTC"`.
    * An IANA name (`"Europe/Tallinn"`) — any, not only the curated ones.
    * A fixed offset (`"UTC+2"`, `"UTC-5:30"`) — what clocks stored before
      2026-12-11. Kept and still offered, labelled "no daylight saving":
      that is exactly what such a clock shows.

  Anything else (a typo, a tampered value) resolves to `"local"`, so a clock
  never shows another place's time by accident.
  """

  use Gettext, backend: PhoenixKitDashboards.Gettext

  @offset_re ~r/^UTC(?<sign>[+-])(?<h>\d{1,2})(?::(?<m>\d{2}))?$/
  @iana_re ~r/^[A-Za-z][A-Za-z0-9_+\-]*(?:\/[A-Za-z0-9_+\-]+){1,2}$/

  # {region, [{city, IANA zone}]} — business hubs, the Baltics in full.
  @cities [
    {gettext_noop("Europe"),
     [
       {gettext_noop("London"), "Europe/London"},
       {gettext_noop("Lisbon"), "Europe/Lisbon"},
       {gettext_noop("Paris"), "Europe/Paris"},
       {gettext_noop("Berlin"), "Europe/Berlin"},
       {gettext_noop("Stockholm"), "Europe/Stockholm"},
       {gettext_noop("Warsaw"), "Europe/Warsaw"},
       {gettext_noop("Helsinki"), "Europe/Helsinki"},
       {gettext_noop("Tallinn"), "Europe/Tallinn"},
       {gettext_noop("Riga"), "Europe/Riga"},
       {gettext_noop("Vilnius"), "Europe/Vilnius"},
       {gettext_noop("Kyiv"), "Europe/Kyiv"},
       {gettext_noop("Istanbul"), "Europe/Istanbul"},
       {gettext_noop("Moscow"), "Europe/Moscow"}
     ]},
    {gettext_noop("Americas"),
     [
       {gettext_noop("New York"), "America/New_York"},
       {gettext_noop("Toronto"), "America/Toronto"},
       {gettext_noop("Chicago"), "America/Chicago"},
       {gettext_noop("Denver"), "America/Denver"},
       {gettext_noop("Los Angeles"), "America/Los_Angeles"},
       {gettext_noop("Mexico City"), "America/Mexico_City"},
       {gettext_noop("São Paulo"), "America/Sao_Paulo"}
     ]},
    {gettext_noop("Middle East & Africa"),
     [
       {gettext_noop("Dubai"), "Asia/Dubai"},
       {gettext_noop("Cairo"), "Africa/Cairo"},
       {gettext_noop("Johannesburg"), "Africa/Johannesburg"}
     ]},
    {gettext_noop("Asia & Pacific"),
     [
       {gettext_noop("Mumbai"), "Asia/Kolkata"},
       {gettext_noop("Bangkok"), "Asia/Bangkok"},
       {gettext_noop("Singapore"), "Asia/Singapore"},
       {gettext_noop("Hong Kong"), "Asia/Hong_Kong"},
       {gettext_noop("Shanghai"), "Asia/Shanghai"},
       {gettext_noop("Tokyo"), "Asia/Tokyo"},
       {gettext_noop("Seoul"), "Asia/Seoul"},
       {gettext_noop("Sydney"), "Australia/Sydney"},
       {gettext_noop("Auckland"), "Pacific/Auckland"}
     ]}
  ]

  @city_names Map.new(Enum.flat_map(@cities, fn {_r, list} -> list end), fn {name, zone} ->
                {zone, name}
              end)

  @typedoc """
  A resolved zone: the viewer's own, an IANA name (`"UTC"` included), or a
  fixed offset in minutes east of UTC.
  """
  @type t :: :local | {:iana, String.t()} | {:offset, integer()}

  @doc """
  What a stored value means. Fixed offsets stay inside real-world bounds
  (UTC-12:00 … UTC+14:00); anything unreadable is `:local`.
  """
  @spec resolve(term()) :: t()
  def resolve("local"), do: :local
  def resolve("UTC"), do: {:iana, "UTC"}

  def resolve(value) when is_binary(value) do
    case Regex.named_captures(@offset_re, value) do
      %{"sign" => sign, "h" => h, "m" => m} -> offset(sign, h, m)
      nil -> if Regex.match?(@iana_re, value), do: {:iana, value}, else: :local
    end
  end

  def resolve(_value), do: :local

  defp offset(sign, h, m) do
    mins = if m == "", do: 0, else: String.to_integer(m)
    total = (String.to_integer(h) * 60 + mins) * if(sign == "-", do: -1, else: 1)

    if mins < 60 and total in (-12 * 60)..(14 * 60), do: {:offset, total}, else: :local
  end

  @doc """
  The city a zone is known by (translated through the caller's gettext), or
  nil for a zone outside the curated list, the viewer's own and UTC.
  """
  @spec city(t()) :: String.t() | nil
  def city({:iana, zone}), do: Map.get(@city_names, zone)
  def city(_zone), do: nil

  @doc """
  What to call a resolved zone, in the current language: a curated city by
  its translated name, any other IANA zone by its last part
  (`"Pacific/Chatham"` is "Chatham"), `"UTC"`, a fixed offset as `"UTC+2"`;
  nil for the viewer's own time.
  """
  @spec display_name(t()) :: String.t() | nil
  def display_name(:local), do: nil
  def display_name({:iana, "UTC"}), do: "UTC"

  def display_name({:offset, m}) do
    sign = if m < 0, do: "-", else: "+"
    a = abs(m)
    min = rem(a, 60)

    "UTC#{sign}#{div(a, 60)}" <>
      if(min > 0, do: ":#{String.pad_leading("#{min}", 2, "0")}", else: "")
  end

  def display_name({:iana, name} = zone) do
    case city(zone) do
      nil -> name |> String.split("/") |> List.last() |> String.replace("_", " ")
      city -> Gettext.gettext(PhoenixKitDashboards.Gettext, city)
    end
  end

  @doc """
  The settings select's options, grouped: the viewer's own time and UTC first,
  the cities by region, then the fixed offsets clocks stored before city zones
  existed (kept so such a clock's setting still shows what it is). Labels are
  msgids; the settings form translates them at render.
  """
  @spec options() :: list()
  def options do
    [
      {gettext_noop("Local (viewer's time)"), "local"},
      {"UTC", "UTC"}
    ] ++
      @cities ++
      [{gettext_noop("Fixed offset (no daylight saving)"), offset_options()}]
  end

  defp offset_options do
    for h <- -12..14, h != 0 do
      value = if h > 0, do: "UTC+#{h}", else: "UTC#{h}"
      {value, value}
    end
  end

  @doc "Every msgid in `options/0`, for the catalog's gettext anchors."
  @spec catalog_strings() :: [String.t()]
  def catalog_strings do
    Enum.flat_map(@cities, fn {region, list} -> [region | Enum.map(list, &elem(&1, 0))] end) ++
      ["Local (viewer's time)", "Fixed offset (no daylight saving)"]
  end
end
