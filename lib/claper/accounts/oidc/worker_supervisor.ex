defmodule Claper.Accounts.Oidc.WorkerSupervisor do
  @moduledoc """
  Supervises one `Oidcc.ProviderConfiguration.Worker` per enabled OIDC provider.

  Every worker is registered under a name derived from the provider slug, so the
  authentication flow can address one provider out of several by URL, and so a
  provider that is edited or disabled in the admin can be restarted or stopped
  without touching the others.

  The name is an atom, not a `Registry` key: `oidcc` resolves the configuration
  worker with `:erlang.whereis/1`, which only accepts an atom, and
  `Oidcc.ProviderConfiguration.Worker` itself requires an atom name. One atom
  per provider, and providers are created by an administrator, so the number of
  atoms stays bounded.
  """
  use DynamicSupervisor

  alias Claper.Accounts.Oidc.Provider

  @worker_prefix "Claper.OidcProviderConfig"

  def start_link(opts \\ []) do
    DynamicSupervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    DynamicSupervisor.init(strategy: :one_for_one, max_restarts: 20, max_seconds: 30)
  end

  @doc """
  Registered name of the configuration worker of a provider slug.
  """
  def worker_name(slug) when is_binary(slug), do: :"#{@worker_prefix}.#{slug}"

  def worker_name(%Provider{slug: slug}), do: worker_name(slug)

  @doc """
  Starts the configuration worker of a provider, unless it already runs.
  """
  def start_provider(%Provider{} = provider), do: start(provider.slug, provider.issuer)

  @doc """
  Stops the configuration worker of a provider.
  """
  def stop_provider(%Provider{} = provider), do: stop(provider.slug)

  @doc """
  Returns the pid of the configuration worker of a slug, or nil.
  """
  def whereis(slug) when is_binary(slug) do
    Process.whereis(worker_name(slug))
  end

  def whereis(%Provider{} = provider), do: whereis(provider.slug)

  @doc """
  Registered names of the configuration workers currently running.
  """
  def provider_names do
    __MODULE__
    |> DynamicSupervisor.which_children()
    |> Enum.flat_map(fn {_id, pid, _type, _modules} -> registered_name(pid) end)
  end

  @doc """
  Stops every configuration worker.
  """
  def stop_all do
    __MODULE__
    |> DynamicSupervisor.which_children()
    |> Enum.each(fn {_id, pid, _type, _modules} ->
      DynamicSupervisor.terminate_child(__MODULE__, pid)
    end)

    :ok
  end

  # A child being restarted has no pid, and a worker that just died has no name.
  defp registered_name(pid) when is_pid(pid) do
    case Process.info(pid, :registered_name) do
      {:registered_name, name} when is_atom(name) -> [name]
      _other -> []
    end
  end

  defp registered_name(_other), do: []

  defp start(slug, issuer) do
    # A provider whose IdP is unreachable must retry in place: oidcc stops the worker by default,
    # and a crash loop would exhaust the restart intensity and take the supervisor down with the
    # workers of every other provider.
    #
    # The restart budget of `init/1` is a defensive margin, not the isolation itself: with
    # :random_exponential oidcc never stops the worker, so one provider cannot consume it. It only
    # bounds a worker that crashes for another reason.
    #
    # oidcc's random_exponential starts at max(backoff_min, backoff_max / 3), so the discovery of an
    # unreachable provider is retried roughly every 10-30 s. A failure of the *key set* alone, on the
    # first load or on a periodic reload, is not retried on that path (oidcc reloads the
    # configuration and skips an unchanged jwks_uri), which is why
    # Claper.Accounts.Oidc.JwksWatchdog reloads the key sets separately, missing or loaded.
    spec =
      {Oidcc.ProviderConfiguration.Worker,
       %{
         issuer: issuer,
         name: worker_name(slug),
         backoff_type: :random_exponential,
         backoff_min: 1_000,
         backoff_max: 30_000
       }}

    case DynamicSupervisor.start_child(__MODULE__, spec) do
      {:ok, pid} -> {:ok, pid}
      {:error, {:already_started, pid}} -> {:ok, pid}
      other -> other
    end
  end

  defp stop(slug) do
    case whereis(slug) do
      nil -> :ok
      pid -> DynamicSupervisor.terminate_child(__MODULE__, pid)
    end
  end
end
