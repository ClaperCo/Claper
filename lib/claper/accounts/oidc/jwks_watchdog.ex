defmodule Claper.Accounts.Oidc.JwksWatchdog do
  @moduledoc """
  Reloads the key sets that `oidcc` does not reload by itself.

  `oidcc` retries a failed JWKS load by reloading the *configuration*
  (`oidcc_provider_configuration_worker.erl`, `handle_continue(load_configuration, …)`), and that
  path skips `load_jwks` when the configuration, and therefore its `jwks_uri`, is unchanged. One
  failed key-set request therefore ends the reloads of a live worker, until the node is restarted:

    * when it was the first one, the worker has no keys and every sign-in of the provider fails;
    * when it was a periodic one, the worker keeps its old keys, so it trusts a key the provider
      has withdrawn and refuses the tokens signed with a new one.

  `refresh_jwks/1` re-runs `load_jwks` itself, so this process calls it on every worker whose
  configuration is loaded, at one of two cadences:

    * a *missing* key set is reloaded on the first check that sees it missing, and then 5 minutes
      later at the earliest. Loaded keys or a new worker process end the episode, so the next
      failure is handled at once again;
    * a *loaded* key set is reloaded every 5 minutes, the first time 5 minutes after the first
      check that sees the worker. Nothing tells from here whether the worker's own reload is still
      scheduled, so it is done for every provider.
  """
  use GenServer

  require Logger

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

  # oidcc schedules its reload at the expiry of the key set (15 min by default) and never retries a
  # failed one, so this is the only thing that then replaces a key set after a rotation, or drops a
  # withdrawn key. Five minutes bounds both, at 12 small requests per hour and per provider.
  @refresh_interval 300_000

  # A check waits up to 5 s for each worker that is blocked in an HTTP request.
  @check_timeout 30_000

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc """
  Requests a key-set reload from every running provider worker that is due for one: a missing key
  set at most once per retry interval, a loaded one once per refresh interval.
  """
  def check(server \\ __MODULE__) do
    GenServer.call(server, :check, @check_timeout)
  end

  @impl true
  def init(opts) do
    state = %{
      interval: Keyword.get(opts, :interval, @interval),
      retry_interval: Keyword.get(opts, :retry_interval, @retry_interval),
      refresh_interval: Keyword.get(opts, :refresh_interval, @refresh_interval),
      rearmed: %{}
    }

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
          entry = check_provider(name, state.rearmed[name], state),
          into: %{},
          do: {name, entry}

    %{state | rearmed: rearmed}
  end

  # Returns the entry to remember for the provider, or nil to forget it.
  #
  # A worker that has not loaded its discovery document yet is left to its own backoff: `load_jwks`
  # matches the stored configuration, so the request would crash it.
  defp check_provider(name, entry, state) do
    pid = Process.whereis(name)

    case key_set(name) do
      :not_loaded -> nil
      :missing -> check_missing(name, pid, entry, state.retry_interval)
      :loaded -> check_loaded(name, pid, entry, state.refresh_interval)
    end
  catch
    # The worker is gone, or blocked in an HTTP request, so the state of its keys is unknown: the
    # entry is kept, as forgetting it would allow a reload before the interval has elapsed.
    #
    # Every class is caught, not only exits: a key set this process cannot read, or a table that is
    # gone because the worker disappeared mid-check, raises. That must not take the watchdog down:
    # the other providers are still checked on this tick.
    kind, reason ->
      Logger.warning(
        "JWKS check of #{inspect(name)} failed: #{Exception.format(kind, reason, __STACKTRACE__)}"
      )

      entry
  end

  # The wait that follows the reload of a loaded key set does not apply to one that has gone missing
  # since: that is a new failure, so it is handled at once.
  defp check_missing(name, pid, %{key_set: :loaded}, interval),
    do: rearm_if_due(name, pid, nil, :missing, interval)

  defp check_missing(name, pid, entry, interval),
    do: rearm_if_due(name, pid, entry, :missing, interval)

  defp check_loaded(name, pid, %{pid: pid} = entry, interval),
    do: rearm_if_due(name, pid, entry, :loaded, interval)

  # A worker that was not seen yet, or that replaced the one that was, is only scheduled: oidcc has
  # just loaded its key set, or its own timer is armed.
  defp check_loaded(_name, pid, _unseen, interval), do: entry(pid, :loaded, interval)

  defp rearm_if_due(name, pid, entry, key_set, interval) do
    now = System.monotonic_time(:millisecond)

    case entry do
      %{pid: ^pid, next_at: next_at} when next_at > now ->
        %{entry | key_set: key_set}

      _none_expired_or_other_worker ->
        rearm(name)
        entry(pid, key_set, interval)
    end
  end

  defp entry(pid, key_set, interval) do
    %{pid: pid, key_set: key_set, next_at: System.monotonic_time(:millisecond) + interval}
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

  defp key_set(name) do
    case @worker.get_provider_configuration(name) do
      :undefined -> :not_loaded
      _configuration -> key_set_state(@worker.get_jwks(name))
    end
  end

  defp key_set_state(:undefined), do: :missing

  # `:jose_jwk.from/1` returns an error instead of raising, and oidcc stores it as the key set, when
  # the `jwks_uri` answers 200 with a JSON body that is not a key set.
  defp key_set_state({:error, _reason}), do: :missing

  # Only an empty *set* is missing: a `jwks_uri` that serves a single bare key has no "keys" list
  # but is loaded.
  defp key_set_state(jwks) do
    case JOSE.JWK.from_record(jwks) do
      %JOSE.JWK{keys: {:jose_jwk_set, []}} -> :missing
      %JOSE.JWK{} -> :loaded
      _other -> :missing
    end
  rescue
    # A value that is not a JWK record is not a key set.
    FunctionClauseError -> :missing
  end
end
