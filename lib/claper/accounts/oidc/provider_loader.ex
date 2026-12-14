defmodule Claper.Accounts.Oidc.ProviderLoader do
  @moduledoc """
  Starts one OIDC configuration worker per stored provider, at boot and again
  whenever the admin changes a provider. It runs as a temporary task, so an
  unreachable provider or a database that is not ready yet is logged instead of
  crashing the application.
  """
  require Logger

  alias Claper.Accounts.Oidc
  alias Claper.Accounts.Oidc.WorkerSupervisor

  def child_spec(_opts) do
    %{
      id: __MODULE__,
      start: {Task, :start_link, [&reload/0]},
      restart: :temporary,
      shutdown: 5_000,
      type: :worker
    }
  end

  @doc """
  Restarts every configuration worker from the current provider list.
  """
  def reload do
    WorkerSupervisor.stop_all()
    load_configured_providers()
    :ok
  rescue
    error ->
      Logger.error("could not load the OIDC providers: #{inspect(error)}")
      :ok
  end

  defp load_configured_providers do
    for provider <- Oidc.list_active_providers() do
      case WorkerSupervisor.start_provider(provider) do
        {:ok, _pid} ->
          :ok

        {:error, reason} ->
          Logger.error("could not start the OIDC provider #{provider.slug}: #{inspect(reason)}")
      end
    end
  end
end
