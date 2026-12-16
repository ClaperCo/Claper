defmodule Claper.Accounts.OidcJwksWatchdogTest.FlakyHttpAdapter do
  @moduledoc false
  # In-process transport: serves the discovery document, and fails the first
  # `config.failures` key-set requests. `config.counter` is an Agent counting them.
  @behaviour :oidcc_http_adapter

  @impl true
  def request(:get, {url, _headers}, _http_options, _request_options, config) do
    url = IO.iodata_to_binary(url)

    if String.ends_with?(url, "/jwks") do
      jwks_response(config)
    else
      {:ok, json(discovery_document(config.issuer))}
    end
  end

  def jwks_calls(counter), do: Agent.get(counter, & &1)

  defp jwks_response(config) do
    call = Agent.get_and_update(config.counter, fn calls -> {calls + 1, calls + 1} end)

    if call <= config.failures do
      {:error, {:failed_connect, [{:to_address, {"127.0.0.1", 1}}, :econnrefused]}}
    else
      {:ok, json(jwks())}
    end
  end

  # Charlists, as httpc returns them: oidcc does not find a binary header name.
  defp json(body) do
    {{~c"HTTP/1.1", 200, ~c"OK"}, [{~c"content-type", ~c"application/json"}], Jason.encode!(body)}
  end

  # A real RSA key is not needed: oidcc only stores the key set.
  defp jwks, do: %{"keys" => [%{"kty" => "oct", "k" => "c2VjcmV0"}]}

  defp discovery_document(issuer) do
    %{
      issuer: issuer,
      authorization_endpoint: issuer <> "/authorize",
      token_endpoint: issuer <> "/token",
      jwks_uri: issuer <> "/jwks",
      scopes_supported: ["openid", "email"],
      response_types_supported: ["code"],
      subject_types_supported: ["public"],
      id_token_signing_alg_values_supported: ["RS256"]
    }
  end
end

defmodule Claper.Accounts.OidcJwksWatchdogTest.ScriptedHttpAdapter do
  @moduledoc false
  # In-process transport: serves the discovery document, and answers each key-set request with the
  # next entry of a script, then with its last one. `config.state` is an Agent holding
  # `{script, calls}`; an entry is a JSON body, or `:fail` for a refused connection.
  @behaviour :oidcc_http_adapter

  @impl true
  def request(:get, {url, _headers}, _http_options, _request_options, config) do
    url = IO.iodata_to_binary(url)

    if String.ends_with?(url, "/jwks") do
      jwks_response(config.state)
    else
      {:ok, json(discovery_document(config.issuer))}
    end
  end

  def calls(state), do: Agent.get(state, fn {_script, calls} -> calls end)

  defp jwks_response(state) do
    entry =
      Agent.get_and_update(state, fn {script, calls} ->
        {Enum.at(script, calls, List.last(script)), {script, calls + 1}}
      end)

    case entry do
      :fail -> {:error, {:failed_connect, [{:to_address, {"127.0.0.1", 1}}, :econnrefused]}}
      body -> {:ok, json(body)}
    end
  end

  # Charlists, as httpc returns them: oidcc does not find a binary header name.
  defp json(body) do
    {{~c"HTTP/1.1", 200, ~c"OK"}, [{~c"content-type", ~c"application/json"}], Jason.encode!(body)}
  end

  defp discovery_document(issuer) do
    %{
      issuer: issuer,
      authorization_endpoint: issuer <> "/authorize",
      token_endpoint: issuer <> "/token",
      jwks_uri: issuer <> "/jwks",
      scopes_supported: ["openid", "email"],
      response_types_supported: ["code"],
      subject_types_supported: ["public"],
      id_token_signing_alg_values_supported: ["RS256"]
    }
  end
end

defmodule Claper.Accounts.OidcJwksWatchdogTest do
  # Guards against a provider whose first key-set request fails keeping a live
  # worker without keys, which refused all its sign-ins until the node restarted.
  #
  # The watchdog of the application is running during these tests, so the
  # assertions must hold whether or not one of its own ticks falls within a test.
  use Claper.DataCase, async: false

  alias Claper.Accounts.Oidc.JwksWatchdog
  alias Claper.Accounts.Oidc.Provider
  alias Claper.Accounts.Oidc.WorkerSupervisor
  alias Claper.Accounts.OidcJwksWatchdogTest.FlakyHttpAdapter
  alias Claper.Accounts.OidcJwksWatchdogTest.ScriptedHttpAdapter

  @issuer "https://flaky.example"
  @slugs ["flaky", "unreachable", "rotating", "bad", "other", "ticking", "broken", "restarted"]

  setup do
    on_exit(fn ->
      for slug <- @slugs, pid = WorkerSupervisor.whereis(slug) do
        DynamicSupervisor.terminate_child(WorkerSupervisor, pid)
      end
    end)
  end

  @tag :capture_log
  test "re-arms a provider whose first key-set request failed" do
    {pid, name, counter} = start_flaky_provider(1)

    wait_until("the configuration never loaded", fn ->
      :oidcc_provider_configuration_worker.get_provider_configuration(name) != :undefined
    end)

    assert Process.alive?(pid)
    assert is_pid(Process.whereis(JwksWatchdog))

    JwksWatchdog.check()

    wait_until("the provider never became ready", fn -> ready?(name) end)

    # At least: a tick of the running watchdog may have re-armed it before check/0.
    assert FlakyHttpAdapter.jwks_calls(counter) >= 2
    assert Process.alive?(pid)
  end

  @tag :capture_log
  test "leaves a worker that has not loaded its configuration to its own backoff" do
    # Port 1 refuses the connection at once, so the discovery fails immediately.
    assert {:ok, pid} =
             WorkerSupervisor.start_provider(%Provider{
               slug: "unreachable",
               issuer: "https://127.0.0.1:1/unreachable"
             })

    JwksWatchdog.check()
    Process.sleep(300)

    # A reload request would have crashed the worker, and the supervisor would have
    # restarted it under another pid.
    assert WorkerSupervisor.whereis("unreachable") == pid
    assert Process.alive?(pid)
  end

  test "does not re-arm a provider whose key set is loaded" do
    {_pid, name, counter} = start_flaky_provider(0)
    wait_until("the provider never became ready", fn -> ready?(name) end)

    calls_before = FlakyHttpAdapter.jwks_calls(counter)
    JwksWatchdog.check()
    Process.sleep(300)

    assert FlakyHttpAdapter.jwks_calls(counter) == calls_before
  end

  @tag :capture_log
  test "does not re-arm the same provider again before the retry interval" do
    {_pid, name, counter} = start_flaky_provider(100)

    wait_until("the configuration never loaded", fn ->
      :oidcc_provider_configuration_worker.get_provider_configuration(name) != :undefined
    end)

    # The first request is the worker's own; the second is the re-arm, from this check or from a
    # tick of the running watchdog.
    JwksWatchdog.check()

    wait_until("the key set was never re-armed", fn ->
      FlakyHttpAdapter.jwks_calls(counter) == 2
    end)

    JwksWatchdog.check()
    Process.sleep(300)

    assert FlakyHttpAdapter.jwks_calls(counter) == 2
  end

  @tag :capture_log
  test "reloads the key set of a provider whose periodic refresh failed" do
    {pid, name, state} =
      start_scripted_provider("rotating", [key_set_of("old"), :fail, key_set_of("new")])

    watchdog =
      start_private_watchdog(interval: 60_000, retry_interval: 50, refresh_interval: 200)

    wait_until("the provider never became ready", fn -> ready?(name) end)
    assert key_ids(name) == ["old"]

    # The first check only schedules the reload.
    assert :ok = JwksWatchdog.check(watchdog)
    assert ScriptedHttpAdapter.calls(state) == 1

    # The reload fails, and the worker keeps the stale key set.
    wait_for_reload(watchdog, state, 2)
    assert Process.alive?(pid)
    assert key_ids(name) == ["old"]

    # The next one picks the rotation up.
    wait_for_reload(watchdog, state, 3)
    assert key_ids(name) == ["new"]
    assert WorkerSupervisor.whereis("rotating") == pid
  end

  @tag :capture_log
  test "keeps checking the other providers when a key set is not a key set" do
    {_pid, bad_name, _state} =
      start_scripted_provider("bad", [%{"error" => "temporarily_unavailable"}])

    # The precondition of the test: oidcc stores the error as the key set.
    wait_until("the error was never stored as the key set", fn ->
      match?({:error, _}, :oidcc_provider_configuration_worker.get_jwks(bad_name))
    end)

    {_pid, other_name, other_state} =
      start_scripted_provider("other", [:fail, key_set_of("old")])

    wait_until("the first key-set request was never made", fn ->
      ScriptedHttpAdapter.calls(other_state) >= 1
    end)

    watchdog = start_private_watchdog(interval: 60_000, retry_interval: 50, refresh_interval: 50)
    ref = Process.monitor(watchdog)

    assert :ok = JwksWatchdog.check(watchdog)

    assert Process.alive?(watchdog)
    refute_received {:DOWN, ^ref, :process, _pid, _reason}
    assert ScriptedHttpAdapter.calls(other_state) >= 2
    wait_until("the other provider never became ready", fn -> ready?(other_name) end)
  end

  test "reloads a loaded key set from its own tick" do
    {_pid, name, state} =
      start_scripted_provider("ticking", [key_set_of("old"), key_set_of("new")])

    wait_until("the provider never became ready", fn -> ready?(name) end)
    assert key_ids(name) == ["old"]

    start_private_watchdog(interval: 25, retry_interval: 25, refresh_interval: 25)

    # The request is counted before its answer is stored, so the stored keys are what to wait for.
    wait_until("the key set was never reloaded", fn -> key_ids(name) == ["new"] end)
    assert ScriptedHttpAdapter.calls(state) >= 2
  end

  @tag :capture_log
  test "re-arms at once a loaded key set that a reload replaced with an error" do
    {_pid, name, state} =
      start_scripted_provider("broken", [
        key_set_of("old"),
        %{"error" => "temporarily_unavailable"},
        key_set_of("new")
      ])

    wait_until("the provider never became ready", fn -> ready?(name) end)

    # The check schedules the next reload of the loaded key set far away.
    watchdog =
      start_private_watchdog(interval: 60_000, retry_interval: 60_000, refresh_interval: 60_000)

    assert :ok = JwksWatchdog.check(watchdog)
    assert ScriptedHttpAdapter.calls(state) == 1

    # As the reload that oidcc schedules at the expiry of the key set does.
    :oidcc_provider_configuration_worker.refresh_jwks(name)
    assert {:error, _reason} = :oidcc_provider_configuration_worker.get_jwks(name)

    assert :ok = JwksWatchdog.check(watchdog)
    assert key_ids(name) == ["new"]
  end

  test "only schedules the reload of a worker that was restarted with its key set loaded" do
    {pid, name, state} = start_scripted_provider("restarted", [key_set_of("old")])
    wait_until("the provider never became ready", fn -> ready?(name) end)

    watchdog =
      start_private_watchdog(interval: 60_000, retry_interval: 60_000, refresh_interval: 60_000)

    assert :ok = JwksWatchdog.check(watchdog)

    Process.exit(pid, :kill)

    wait_until("the worker was never restarted", fn ->
      WorkerSupervisor.whereis("restarted") not in [nil, pid] and ready?(name)
    end)

    # The second request is the restarted worker's own.
    assert :ok = JwksWatchdog.check(watchdog)
    assert ScriptedHttpAdapter.calls(state) == 2
  end

  defp start_scripted_provider(slug, script) do
    state = start_supervised!({Agent, fn -> {script, 0} end}, id: {:scripted, slug})
    name = WorkerSupervisor.worker_name(slug)
    issuer = "https://#{slug}.example"

    spec =
      {Oidcc.ProviderConfiguration.Worker,
       %{
         issuer: issuer,
         name: name,
         backoff_type: :random_exponential,
         provider_configuration_opts: %{
           request_opts: %{
             http_adapter: {ScriptedHttpAdapter, %{state: state, issuer: issuer}}
           }
         }
       }}

    assert {:ok, pid} = DynamicSupervisor.start_child(WorkerSupervisor, spec)
    {pid, name, state}
  end

  # An unregistered instance, so a test drives its own intervals and not the application's.
  defp start_private_watchdog(opts) do
    pid = start_supervised!({JwksWatchdog, [name: nil] ++ opts})
    assert is_pid(pid)
    pid
  end

  defp key_set_of(kid), do: %{"keys" => [%{"kty" => "oct", "k" => "c2VjcmV0", "kid" => kid}]}

  defp key_ids(name) do
    %JOSE.JWK{keys: {:jose_jwk_set, keys}} =
      name |> :oidcc_provider_configuration_worker.get_jwks() |> JOSE.JWK.from_record()

    for key <- keys, do: JOSE.JWK.from_record(key).fields["kid"]
  end

  defp wait_for_reload(watchdog, state, expected, attempts \\ 40)

  defp wait_for_reload(_watchdog, _state, expected, 0),
    do: flunk("the key set was never requested #{expected} times")

  defp wait_for_reload(watchdog, state, expected, attempts) do
    assert :ok = JwksWatchdog.check(watchdog)

    unless ScriptedHttpAdapter.calls(state) >= expected do
      Process.sleep(25)
      wait_for_reload(watchdog, state, expected, attempts - 1)
    end
  end

  defp start_flaky_provider(failures) do
    counter = start_supervised!({Agent, fn -> 0 end})
    name = WorkerSupervisor.worker_name("flaky")

    spec =
      {Oidcc.ProviderConfiguration.Worker,
       %{
         issuer: @issuer,
         name: name,
         backoff_type: :random_exponential,
         provider_configuration_opts: %{
           request_opts: %{
             http_adapter:
               {FlakyHttpAdapter, %{counter: counter, failures: failures, issuer: @issuer}}
           }
         }
       }}

    assert {:ok, pid} = DynamicSupervisor.start_child(WorkerSupervisor, spec)
    {pid, name, counter}
  end

  defp ready?(name) do
    match?(
      {:ok, _context},
      Oidcc.ClientContext.from_configuration_worker(name, "client-id", "client-secret")
    )
  end

  defp wait_until(message, condition, attempts \\ 20)

  defp wait_until(message, _condition, 0), do: flunk(message)

  defp wait_until(message, condition, attempts) do
    unless condition.() do
      Process.sleep(100)
      wait_until(message, condition, attempts - 1)
    end
  end
end
