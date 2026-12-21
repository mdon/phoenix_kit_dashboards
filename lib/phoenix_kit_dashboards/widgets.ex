defmodule PhoenixKitDashboards.Widgets do
  @moduledoc """
  The built-in widget catalog shipped with this module.

  These give a dashboard immediate value even on a host with zero widget
  providers installed. Each entry follows the same plain-map contract that
  external providers use (see `PhoenixKitDashboards.Widget`), so the built-ins
  are also a worked reference for module authors.
  """

  use Gettext, backend: PhoenixKitDashboards.Gettext

  alias PhoenixKitDashboards.Widgets.ClockWidget
  alias PhoenixKitDashboards.Widgets.CountdownWidget
  alias PhoenixKitDashboards.Widgets.ModuleStatsWidget
  alias PhoenixKitDashboards.Widgets.NoteWidget
  alias PhoenixKitDashboards.Widgets.WorldClockWidget

  # Catalog strings are DATA (the provider contract passes plain maps), so they
  # are translated dynamically at render (`Web.Helpers.translate_catalog/1`).
  # The extractor only sees literals — this anchor keeps the built-ins' strings
  # in the POT files. (Provider modules own their catalog strings the same way.)
  @doc false
  def __catalog_strings__ do
    [
      gettext_noop("Note"),
      gettext_noop("A free-text note for reminders, links, or context — Markdown supported."),
      gettext_noop("Title"),
      gettext_noop("Body"),
      gettext_noop("Clock"),
      gettext_noop("The time in any city or the viewer's own — normal, digital or analog."),
      gettext_noop("Automatic"),
      gettext_noop("24-hour"),
      gettext_noop("12-hour"),
      gettext_noop("Normal"),
      gettext_noop("Digital"),
      gettext_noop("Analog"),
      gettext_noop("Label"),
      gettext_noop("Timezone"),
      gettext_noop("Show timezone"),
      gettext_noop("Time format"),
      gettext_noop("Seconds"),
      gettext_noop("When there is room"),
      gettext_noop("Always"),
      gettext_noop("Never"),
      gettext_noop("Show the date"),
      gettext_noop("Numbers on the dial"),
      gettext_noop("World clock"),
      gettext_noop(
        "Several places at once: the time there, the day, and how far ahead or behind they are."
      ),
      gettext_noop("Place 1"),
      gettext_noop("Place 2"),
      gettext_noop("Place 3"),
      gettext_noop("Place 4"),
      gettext_noop("Place 5"),
      gettext_noop("Place 6"),
      gettext_noop("Countdown"),
      gettext_noop("The time left until a moment, then the time since or a message."),
      gettext_noop("Date and time"),
      gettext_noop("When it is reached"),
      gettext_noop("Count the time since"),
      gettext_noop("Show a message"),
      gettext_noop("Message"),
      gettext_noop("Module stats"),
      gettext_noop("Show the config/stats map any PhoenixKit module exposes via get_config/0."),
      gettext_noop("Detailed (table)"),
      gettext_noop("Compact (counts)"),
      gettext_noop("Module"),
      gettext_noop("Items")
    ]
  end

  @doc "List of built-in widget definitions (plain maps)."
  @spec builtin() :: [map()]
  def builtin do
    [
      %{
        key: "core.note",
        name: "Note",
        description: "A free-text note for reminders, links, or context — Markdown supported.",
        icon: "hero-pencil-square",
        component: NoteWidget,
        default_size: %{w: 16, h: 8},
        min_size: %{w: 8, h: 4},
        category: "Built-in",
        settings_schema: [
          %{key: "title", type: :string, label: "Title", default: "Note"},
          %{key: "body", type: :text, label: "Body", default: ""}
        ]
      },
      %{
        key: "core.clock",
        name: "Clock",
        description: "The time in any city or the viewer's own — normal, digital or analog.",
        icon: "hero-clock",
        component: ClockWidget,
        default_size: %{w: 12, h: 8},
        min_size: %{w: 8, h: 4},
        # No refresh_interval: the BROWSER keeps the time (live_time/1 and the
        # clock-face hook), so the server sends nothing while it ticks.
        views: [
          %{key: "normal", name: "Normal", min_size: %{w: 8, h: 4}},
          %{key: "digital", name: "Digital", min_size: %{w: 12, h: 4}},
          # A dial needs a squarer box (a box too small for one shows the
          # digits instead).
          %{key: "analog", name: "Analog", min_size: %{w: 8, h: 8}}
        ],
        category: "Built-in",
        settings_schema: [
          %{key: "label", type: :string, label: "Label", default: ""},
          %{
            key: "timezone",
            type: :select,
            label: "Timezone",
            options: ClockWidget.timezone_options(),
            default: "local"
          },
          %{key: "show_timezone", type: :boolean, label: "Show timezone", default: false},
          %{
            key: "format",
            type: :select,
            label: "Time format",
            options: [{"Automatic", "auto"}, {"24-hour", "24h"}, {"12-hour", "12h"}],
            default: "auto"
          },
          %{
            key: "seconds",
            type: :select,
            label: "Seconds",
            options: [{"When there is room", "auto"}, {"Always", "always"}, {"Never", "never"}],
            default: "auto"
          },
          %{key: "show_date", type: :boolean, label: "Show the date", default: true},
          %{
            key: "numbers",
            type: :boolean,
            label: "Numbers on the dial",
            default: false,
            views: ["analog"]
          }
        ]
      },
      %{
        key: "core.world_clock",
        name: "World clock",
        description:
          "Several places at once: the time there, the day, and how far ahead or behind they are.",
        icon: "hero-globe-alt",
        component: WorldClockWidget,
        default_size: %{w: 14, h: 8},
        min_size: %{w: 10, h: 4},
        views: [
          %{key: "normal", name: "Normal", min_size: %{w: 10, h: 4}},
          %{key: "digital", name: "Digital", min_size: %{w: 10, h: 4}},
          %{key: "analog", name: "Analog", min_size: %{w: 16, h: 6}}
        ],
        category: "Built-in",
        settings_schema:
          [%{key: "label", type: :string, label: "Title", default: ""}] ++
            Enum.zip_with(
              [
                WorldClockWidget.city_keys(),
                ["local", "Europe/London", "America/New_York", "Asia/Tokyo", "", ""],
                1..6
              ],
              fn [key, default, n] ->
                %{
                  key: key,
                  type: :select,
                  label: "Place #{n}",
                  options: WorldClockWidget.city_options(),
                  default: default
                }
              end
            ) ++
            [
              %{
                key: "format",
                type: :select,
                label: "Time format",
                options: [{"Automatic", "auto"}, {"24-hour", "24h"}, {"12-hour", "12h"}],
                default: "auto"
              }
            ]
      },
      %{
        key: "core.countdown",
        name: "Countdown",
        description: "The time left until a moment, then the time since or a message.",
        icon: "hero-clock",
        component: CountdownWidget,
        default_size: %{w: 12, h: 6},
        min_size: %{w: 8, h: 4},
        views: [
          %{key: "normal", name: "Normal", min_size: %{w: 8, h: 4}},
          %{key: "digital", name: "Digital", min_size: %{w: 12, h: 4}}
        ],
        category: "Built-in",
        settings_schema: [
          %{key: "label", type: :string, label: "Label", default: ""},
          %{key: "target", type: :datetime, label: "Date and time", default: ""},
          %{
            key: "timezone",
            type: :select,
            label: "Timezone",
            options: ClockWidget.timezone_options(),
            default: "local"
          },
          %{
            key: "after",
            type: :select,
            label: "When it is reached",
            options: [{"Count the time since", "count_up"}, {"Show a message", "message"}],
            default: "count_up"
          },
          %{key: "message", type: :string, label: "Message", default: ""}
        ]
      },
      %{
        key: "core.module_stats",
        name: "Module stats",
        description: "Show the config/stats map any PhoenixKit module exposes via get_config/0.",
        icon: "hero-chart-bar",
        component: ModuleStatsWidget,
        default_size: %{w: 16, h: 8},
        min_size: %{w: 8, h: 4},
        # No refresh_interval by design: a module's get_config/0 stats change
        # slowly (installed-module counts, config), so this widget is static —
        # reopen the dashboard to re-read. Only the clock declares a refresh.
        # Two render variants — the widget also collapses to the compact layout
        # automatically when the instance is sized too small for the table.
        views: [
          %{key: "detailed", name: "Detailed (table)"},
          %{key: "compact", name: "Compact (counts)"}
        ],
        category: "Built-in",
        settings_schema: [
          %{
            key: "module_key",
            type: :select,
            label: "Module",
            options: ModuleStatsWidget.module_options(),
            default: ""
          },
          # The N-slot row budget for the detailed view: the box divides into
          # this many rows; type scales to the slot. Nothing ever scrolls.
          %{key: "items", type: :number, label: "Items", default: 6}
        ]
      }
    ]
  end
end
