defmodule PhoenixKitDashboards.Test.TickerWidget do
  @moduledoc """
  A test-only widget the SERVER refreshes every second (it renders the
  server's time). The built-in clock no longer ticks from the server (the
  browser keeps its time), but other modules' widgets still poll through the
  refresh loop, so the loop is tested with this.
  """
  use Phoenix.LiveComponent

  @doc "The provider contract: one ticking widget."
  def phoenix_kit_widgets do
    [
      %{
        key: "test.ticker",
        name: "Ticker",
        component: __MODULE__,
        refresh_interval: 1000
      }
    ]
  end

  @impl true
  def update(assigns, socket) do
    {:ok, assign(socket, id: assigns.id, now: Calendar.strftime(DateTime.utc_now(), "%H:%M:%S"))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <span class="test-ticker">{@now}</span>
    """
  end
end
