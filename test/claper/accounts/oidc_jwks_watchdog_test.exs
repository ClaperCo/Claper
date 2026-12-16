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

  @issuer "https://flaky.example"

  setup do
    on_exit(fn ->
      for slug <- ["flaky", "unreachable"], pid = WorkerSupervisor.whereis(slug) do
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
