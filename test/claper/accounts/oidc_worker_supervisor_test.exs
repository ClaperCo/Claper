defmodule Claper.Accounts.OidcWorkerSupervisorTest do
  # Guards against an unreachable IdP crash-looping its permanent worker until the
  # DynamicSupervisor exceeds its restart intensity and dies with every sibling,
  # which locked all the providers out until the node was restarted.
  use Claper.DataCase, async: false

  alias Claper.Accounts.Oidc.Provider
  alias Claper.Accounts.Oidc.ProviderLoader
  alias Claper.Accounts.Oidc.WorkerSupervisor

  setup do
    on_exit(fn ->
      for slug <- ["broken", "stub"], pid = WorkerSupervisor.whereis(slug) do
        if Process.alive?(pid), do: DynamicSupervisor.terminate_child(WorkerSupervisor, pid)
      end

      ProviderLoader.reload()
    end)
  end

  @tag :capture_log
  test "an unreachable provider takes down neither the supervisor nor its siblings" do
    # The supervisor and the healthy sibling are recorded before the failing
    # provider starts: its crash loop only needs a few milliseconds, so a pid read
    # afterwards could already be the one of a restarted supervisor.
    sup_pid = Process.whereis(WorkerSupervisor)
    assert is_pid(sup_pid)

    spec =
      {Oidcc.ProviderConfiguration.Worker,
       %{
         issuer: "https://stub.example",
         name: WorkerSupervisor.worker_name("stub"),
         backoff_type: :random_exponential,
         provider_configuration_opts: %{
           request_opts: %{http_adapter: {Claper.OidcStubHttpAdapter, %{}}}
         }
       }}

    assert {:ok, stub_pid} = DynamicSupervisor.start_child(WorkerSupervisor, spec)
    wait_until_loaded(20)

    # Port 1 refuses the connection at once, so the discovery fails immediately.
    assert {:ok, broken_pid} =
             WorkerSupervisor.start_provider(%Provider{
               slug: "broken",
               issuer: "https://127.0.0.1:1/broken"
             })

    # Past the 5 s window of the default restart intensity.
    Process.sleep(6_500)

    assert Process.whereis(WorkerSupervisor) == sup_pid

    assert WorkerSupervisor.whereis("broken") == broken_pid
    assert Process.alive?(broken_pid)

    assert WorkerSupervisor.whereis("stub") == stub_pid
    assert Process.alive?(stub_pid)
    assert {:ok, _context} = stub_client_context()
  end

  defp wait_until_loaded(0), do: flunk("the stub provider never loaded its configuration")

  defp wait_until_loaded(attempts) do
    case stub_client_context() do
      {:ok, _context} ->
        :ok

      {:error, :provider_not_ready} ->
        Process.sleep(100)
        wait_until_loaded(attempts - 1)
    end
  end

  defp stub_client_context do
    Oidcc.ClientContext.from_configuration_worker(
      WorkerSupervisor.worker_name("stub"),
      "client-id",
      "client-secret"
    )
  end
end
