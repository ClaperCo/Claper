defmodule ClaperWeb.UserOidcFailureSecrecyTest.StubHttpAdapter do
  @moduledoc false
  # Serves the discovery document and the keys to the configuration worker. oidcc
  # does not hand this adapter over to the token request, which goes to the
  # loopback endpoint below.
  @behaviour :oidcc_http_adapter

  @impl true
  def request(:get, {url, _headers}, _http_options, _request_options, config) do
    body =
      if url |> IO.iodata_to_binary() |> String.ends_with?("/jwks"),
        do: jwks(),
        else: discovery_document(config.token_endpoint)

    headers = [{~c"content-type", ~c"application/json"}]
    {:ok, {{~c"HTTP/1.1", 200, ~c"OK"}, headers, Jason.encode!(body)}}
  end

  # oidcc only looks at an unsigned token when the key set is not empty.
  defp jwks, do: %{"keys" => [%{"kty" => "oct", "k" => "c2VjcmVjeQ"}]}

  # oidcc only reports :none_alg_used for a provider that announces "none".
  defp discovery_document(token_endpoint) do
    %{
      issuer: "https://secrecy.example",
      authorization_endpoint: "https://secrecy.example/authorize",
      token_endpoint: token_endpoint,
      jwks_uri: "https://secrecy.example/jwks",
      scopes_supported: ["openid", "email"],
      response_types_supported: ["code"],
      subject_types_supported: ["public"],
      id_token_signing_alg_values_supported: ["RS256", "none"]
    }
  end
end

defmodule ClaperWeb.UserOidcFailureSecrecyTest.TokenEndpoint do
  @moduledoc false
  # Answers the code exchange with an unsigned id token, which oidcc refuses with
  # {:none_alg_used, %Oidcc.Token{}}: a tuple that carries the three tokens.
  @behaviour Plug

  import Plug.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(200, Jason.encode!(token_response()))
  end

  def unsecured_id_token do
    claims = %{
      "iss" => "https://secrecy.example",
      "sub" => "secrecy-sub",
      "aud" => "secrecy-client",
      "iat" => 1_700_000_000,
      "exp" => 4_102_444_800,
      "nonce" => "nonce",
      "email" => "person@example.com"
    }

    encode_part(%{"alg" => "none", "typ" => "JWT"}) <> "." <> encode_part(claims) <> "."
  end

  defp token_response do
    %{
      "access_token" => "SECRET_ACCESS_TOKEN",
      "token_type" => "Bearer",
      "refresh_token" => "SECRET_REFRESH_TOKEN",
      "id_token" => unsecured_id_token()
    }
  end

  defp encode_part(part), do: part |> Jason.encode!() |> Base.url_encode64(padding: false)
end

defmodule ClaperWeb.UserOidcFailureSecrecyTest do
  use ClaperWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Claper.Accounts.Oidc
  alias Claper.Accounts.Oidc.WorkerSupervisor
  alias ClaperWeb.UserOidcAuth
  alias ClaperWeb.UserOidcFailureSecrecyTest.StubHttpAdapter
  alias ClaperWeb.UserOidcFailureSecrecyTest.TokenEndpoint

  defp token do
    %Oidcc.Token{
      id: %Oidcc.Token.Id{token: "SECRET_ID_TOKEN", claims: %{"sub" => "x"}},
      access: %Oidcc.Token.Access{token: "SECRET_ACCESS_TOKEN", expires: 0, type: "Bearer"},
      refresh: %Oidcc.Token.Refresh{token: "SECRET_REFRESH_TOKEN"},
      scope: :undefined
    }
  end

  describe "failure_detail/1, shown on the failure page" do
    test "text written by our own code is shown as it is" do
      assert UserOidcAuth.failure_detail("unknown or disabled provider: nope") ==
               "unknown or disabled provider: nope"
    end

    test "a non-textual reason becomes a generic sentence, never the term" do
      detail = UserOidcAuth.failure_detail({:none_alg_used, token()})

      assert detail == "the provider rejected the sign-in"
      refute detail =~ "SECRET_ID_TOKEN"
      refute detail =~ "SECRET_ACCESS_TOKEN"
      refute detail =~ "SECRET_REFRESH_TOKEN"
      refute detail =~ "none_alg_used"
    end
  end

  describe "error_tag/1, written to the log" do
    test "the log keeps the tag and none of the tokens" do
      tag = UserOidcAuth.error_tag({:none_alg_used, token()})

      assert tag =~ "none_alg_used"
      refute tag =~ "SECRET_ID_TOKEN"
      refute tag =~ "SECRET_ACCESS_TOKEN"
      refute tag =~ "SECRET_REFRESH_TOKEN"
    end

    test "a tuple reason for the token endpoint keeps only the failure tag" do
      tag =
        UserOidcAuth.error_tag(
          {:failed_connect, [{:to_address, {"127.0.0.1", 1}}, :econnrefused]}
        )

      assert tag =~ "failed_connect"
      refute tag =~ "econnrefused"
    end

    test "an atom reason stays readable" do
      assert UserOidcAuth.error_tag(:provider_not_ready) == ":provider_not_ready"
    end

    test "a textual reason stays readable" do
      assert UserOidcAuth.error_tag("state mismatch: received x, saved y") ==
               "state mismatch: received x, saved y"
    end

    test "a term without a tag is never written" do
      for reason <- [token(), [token()], %{token: token()}, {token(), :error}, {}] do
        assert UserOidcAuth.error_tag(reason) == "unexpected error term"
      end
    end
  end

  describe "the callback" do
    @tag :capture_log
    test "a token exchange failing with a tuple renders the failure page and leaks nothing", %{
      conn: conn
    } do
      start_provider(start_token_endpoint())

      conn =
        init_test_session(conn, %{
          oidc_state: "state",
          oidc_nonce: "nonce",
          pkce_verifier: "verifier",
          oidc_provider_slug: "secrecy"
        })

      {conn, log} =
        with_log(fn -> get(conn, ~p"/users/auth/secrecy/callback?code=abc&state=state") end)

      # A 500 here would mean that rendering the failure page raised.
      body = html_response(conn, 401)

      assert body =~ "Authentication failed: the provider rejected the sign-in"
      refute body =~ "none_alg_used"

      # The tag proves that the exchange failed on the term carrying the tokens.
      assert log =~ "OIDC authentication failed: :none_alg_used"

      for output <- [body, log] do
        refute output =~ TokenEndpoint.unsecured_id_token()
        refute output =~ "SECRET_ACCESS_TOKEN"
        refute output =~ "SECRET_REFRESH_TOKEN"
      end
    end
  end

  defp start_token_endpoint do
    start_supervised!(
      {Plug.Cowboy,
       scheme: :http,
       plug: TokenEndpoint,
       options: [ip: {127, 0, 0, 1}, port: 0, ref: TokenEndpoint]}
    )

    "http://127.0.0.1:#{:ranch.get_port(TokenEndpoint)}/token"
  end

  defp start_provider(token_endpoint) do
    {:ok, _provider} =
      Oidc.create_provider(%{
        name: "Secrecy SSO",
        slug: "secrecy",
        issuer: "https://secrecy.example",
        client_id: "secrecy-client",
        client_secret: "secrecy-secret",
        redirect_uri: "http://localhost:4000/users/auth/secrecy/callback"
      })

    {:ok, pid} =
      DynamicSupervisor.start_child(
        WorkerSupervisor,
        {Oidcc.ProviderConfiguration.Worker,
         %{
           issuer: "https://secrecy.example",
           name: WorkerSupervisor.worker_name("secrecy"),
           backoff_type: :random_exponential,
           provider_configuration_opts: %{
             request_opts: %{http_adapter: {StubHttpAdapter, %{token_endpoint: token_endpoint}}}
           }
         }}
      )

    on_exit(fn -> DynamicSupervisor.terminate_child(WorkerSupervisor, pid) end)

    wait_until_loaded(20)
  end

  defp wait_until_loaded(0), do: flunk("the provider configuration was never loaded")

  defp wait_until_loaded(attempts) do
    case Oidcc.ClientContext.from_configuration_worker(
           WorkerSupervisor.worker_name("secrecy"),
           "secrecy-client",
           "secrecy-secret"
         ) do
      {:ok, _client_context} ->
        :ok

      {:error, :provider_not_ready} ->
        Process.sleep(100)
        wait_until_loaded(attempts - 1)
    end
  end
end
