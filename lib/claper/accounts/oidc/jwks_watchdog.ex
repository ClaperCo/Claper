defmodule Claper.Accounts.Oidc.JwksWatchdog do
  @moduledoc """
  Re-arms the key-set load of a provider whose configuration loaded but whose JWKS did not.

  `oidcc` retries a failed JWKS load by reloading the *configuration*
  (`oidcc_provider_configuration_worker.erl`, `handle_continue(load_configuration, …)`), and that
  path skips `load_jwks` when the configuration, and therefore its `jwks_uri`, is unchanged. A
  provider that answers discovery and then fails its key-set request once therefore keeps a live
  worker with an empty key set, and every sign-in of that provider fails until the node is
  restarted. `refresh_jwks/1` re-runs `load_jwks` itself, so this process calls it on the workers
  whose keys are still missing.

  The first reload is requested on the first check that sees the key set missing, and the next one
  5 minutes later at the earliest, per provider. Loaded keys or a new worker process end the
  episode, so the next failure is handled at once again.
  """
  use GenServer

  alias Claper.Accounts.Oidc.WorkerSupervisor

  # The Erlang module is used instead of `Oidcc.ProviderConfiguration.Worker` because the getters of
  # the Elixir wrapper convert the record they read, and so do not accept the `:undefined` of a
  # configuration or a key set that never loaded, which is the very case to detect here.
  @worker :oidcc_provider_configuration_worker

  # Same order of magnitude as the backoff of a worker whose discovery failed: oidcc's
  # random_exponential starts at max(1_000, 30_000 / 3), so a missing key set is noticed about as
  # fast as a failed discovery is retried.
  @interval 10_000

  # A key set that is missing is re-armed on the first tick that sees it missing — that is the case
  # a single failed key-set request leaves behind — and then at most once per interval, so a provider
  # that stays broken is not hammered and an IdP that is down for hours still recovers on its own.
  #
  # The spacing is also what limits the retry chains inside oidcc: each failed attempt arms a timer
  # of its own (`handle_backoff_retry/3`) and those chains cannot be cancelled from here, so a retry
  # every tick would add one chain per tick for as long as the provider's discovery also fails. One
  # chain per interval is still added during such an outage; they all end once discovery answers.
  @retry_interval 300_000

  # A check waits up to 5 s for each worker that is blocked in an HTTP request.
  @check_timeout 30_000

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Requests a key-set reload from every running provider worker whose key set is missing, unless one
  was already requested from that worker within the retry interval.
  """
  def check do
    GenServer.call(__MODULE__, :check, @check_timeout)
  end

  @impl true
  def init(opts) do
    state = %{interval: Keyword.get(opts, :interval, @interval), rearmed: %{}}
    {:ok, state, {:continue, :schedule}}
  end

  @impl true
  def handle_continue(:schedule, state) do
    Process.send_after(self(), :check, state.interval)
    {:noreply, state}
  end

  @impl true
  def handle_call(:check, _from, state) do
    {:reply, :ok, check_providers(state)}
  end

  @impl true
  def handle_info(:check, state) do
    {:noreply, check_providers(state), {:continue, :schedule}}
  end

  # The map is rebuilt from the running workers, so a provider that is gone is forgotten.
  defp check_providers(state) do
    rearmed =
      for name <- WorkerSupervisor.provider_names(),
          entry = check_provider(name, state.rearmed[name]),
          into: %{},
          do: {name, entry}

    %{state | rearmed: rearmed}
  end

  # Returns the entry to remember for the provider, or nil to forget it.
  #
  # A worker that has not loaded its discovery document yet is left to its own backoff: `load_jwks`
  # matches the stored configuration, so the request would crash it.
  defp check_provider(name, entry) do
    pid = Process.whereis(name)

    if missing_keys?(name), do: rearm_if_due(name, pid, entry), else: nil
  catch
    # The worker is gone, or blocked in an HTTP request, so the state of its keys is unknown: the
    # entry is kept, as forgetting it would allow a reload before the interval has elapsed.
    :exit, _reason -> entry
  end

  defp rearm_if_due(name, pid, entry) do
    now = System.monotonic_time(:millisecond)

    case entry do
      %{pid: ^pid, next_at: next_at} when next_at > now ->
        entry

      _none_expired_or_other_worker ->
        rearm(name)
        %{pid: pid, next_at: now + @retry_interval}
    end
  end

  # Casts the reload, then waits for the worker to answer. oidcc does not export the form that
  # only casts, but the wait is bounded by the default gen_server timeout (5 s), not by the HTTP
  # one, and the reload goes on in the worker when it expires.
  defp rearm(name) do
    @worker.refresh_jwks(name)
  catch
    # The worker is gone, or still busy with the reload: nothing more to do on this tick.
    :exit, _reason -> :ok
  end

  defp missing_keys?(name) do
    case @worker.get_provider_configuration(name) do
      :undefined -> false
      _configuration -> empty_key_set?(@worker.get_jwks(name))
    end
  end

  defp empty_key_set?(:undefined), do: true

  # Only an empty *set* is missing: a `jwks_uri` that serves a single bare key has no "keys" list
  # but is loaded.
  defp empty_key_set?(jwks) do
    match?(%JOSE.JWK{keys: {:jose_jwk_set, []}}, JOSE.JWK.from_record(jwks))
  end
end
