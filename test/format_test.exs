defmodule PhoenixKitDashboards.FormatTest do
  use ExUnit.Case, async: true

  alias PhoenixKitDashboards.Format

  doctest Format

  @nb "\u00A0"

  test "grouping and the decimal mark follow the language" do
    assert Format.number(1_234_567, "en") == "1,234,567"
    assert Format.number(1_234_567, "et") == "1#{@nb}234#{@nb}567"
    assert Format.number(1_234_567, "ru-RU") == "1#{@nb}234#{@nb}567"
    assert Format.number(12.25, "en", 1) == "12.3" or Format.number(12.25, "en", 1) == "12.2"
    assert Format.number(-1500, "en") == "−1,500"
    assert Format.number(0, "en") == "0"
    assert Format.number(nil, "en") == ""
  end

  test "money is whole units with the currency where the language puts it" do
    assert Format.money(1_234_567, "en") == "€12,346"
    assert Format.money(1_234_567, "et") == "12#{@nb}346#{@nb}€"
    assert Format.money(-50_000, "en") == "−€500"
    assert Format.money(10_000, "en", "USD") == "$100"
  end

  test "compact forms for small boxes" do
    assert Format.compact(950, "en") == "950"
    assert Format.compact(1_200, "en") == "1.2k"
    assert Format.compact(1_000, "en") == "1k"
    assert Format.compact(48_400, "en") == "48k"
    assert Format.compact(3_400_000, "en") == "3.4M"
    # Chosen by the ROUNDED value: never "1,000k" or "10.0k".
    assert Format.compact(999_600, "en") == "1M"
    assert Format.compact(9_960, "en") == "10k"
    assert Format.compact(999.6, "en") == "1k"
    assert Format.compact(2_500_000_000, "en") == "2.5B"
    assert Format.compact(1_000_000_000, "et") == "1#{@nb}mld"
    assert Format.compact(1_200, "et") == "1,2#{@nb}tuh"
    assert Format.compact(3_400_000, "ru") == "3,4#{@nb}млн"
    assert Format.compact_money(4_840_000, "en") == "€48k"
    assert Format.money(1_234, "en", "JPY") == "JPY1,234"
    assert Format.compact_money(4_840_000, "et") == "48#{@nb}tuh#{@nb}€"
  end
end
