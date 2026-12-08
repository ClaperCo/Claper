defmodule ClaperWeb.FreshAssets do
  @moduledoc """
  Loads a page again when it reconnects to a newer release. LiveView would
  otherwise render the new markup against the stylesheet and script the page
  was opened with, and a phone left open through an update loses its layout.
  """

  import Phoenix.LiveView

  def on_mount(:default, _params, _session, socket) do
    if connected?(socket) and static_changed?(socket) do
      {:cont, attach_hook(socket, :fresh_assets, :handle_params, &reload/3)}
    else
      {:cont, socket}
    end
  end

  defp reload(_params, uri, socket), do: {:halt, redirect(socket, external: uri)}
end
