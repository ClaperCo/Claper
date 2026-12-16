defmodule ClaperWeb.UserOidcNoIdTokenTest.StubHttpAdapter do
  @moduledoc false
  # Serves the discovery document and the keys to the configuration worker. oidcc
  # does not hand this adapter over to the token request, which goes to the
  # loopback endpoint below.
  @behaviour :oidcc_http_adapter

  @impl true
  def request(:get, {url, _headers}, _http_options, _request_options, config) do
    body =
      if url |> IO.iodata_to_binary() |> String.ends_with?("/jwks"),
        do: config.jwks,
        else: discovery_document(config.token_endpoint)

    headers = [{~c"content-type", ~c"application/json"}]
    {:ok, {{~c"HTTP/1.1", 200, ~c"OK"}, headers, Jason.encode!(body)}}
  end

  defp discovery_document(token_endpoint) do
    %{
      issuer: "https://noidtoken.example",
      authorization_endpoint: "https://noidtoken.example/authorize",
      token_endpoint: token_endpoint,
      jwks_uri: "https://noidtoken.example/jwks",
      scopes_supported: ["openid", "email", "profile"],
      response_types_supported: ["code"],
      subject_types_supported: ["public"],
      id_token_signing_alg_values_supported: ["RS256"]
    }
  end
end

defmodule ClaperWeb.UserOidcNoIdTokenTest.TokenEndpoint do
  @moduledoc false
  # Answers the code exchange with the response the test chose. It is read on each
  # request, not passed as a plug option: an id token carries the nonce of its
  # sign-in, which exists only once this endpoint runs and the sign-in has started.
  @behaviour Plug

  import Plug.Conn

  def put_response(response), do: :persistent_term.put(__MODULE__, response)

  def delete_response, do: :persistent_term.erase(__MODULE__)

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(200, Jason.encode!(:persistent_term.get(__MODULE__)))
  end
end

defmodule ClaperWeb.UserOidcNoIdTokenTest do
  @moduledoc """
  Locks in that a provider answering the code exchange with 200 but no id token, or
  with a valid id token but no access token, is a handled sign-in failure: a 401 with
  a generic sentence, and no token in the page or in the log. Left unhandled, it
  crashes the controller, and the crash report writes the whole token struct to the log.

  The application is served over a real listener on loopback, so the status and the
  log lines are the ones a deployment would produce.
  """

  use ClaperWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Claper.Accounts.Oidc
  alias Claper.Accounts.Oidc.WorkerSupervisor
  alias ClaperWeb.UserOidcNoIdTokenTest.StubHttpAdapter
  alias ClaperWeb.UserOidcNoIdTokenTest.TokenEndpoint

  @app_server_ref ClaperWeb.UserOidcNoIdTokenTest.AppServer
  @issuer "https://noidtoken.example"

  setup do
    # The requests run in Cowboy processes, which need the sandboxed connection too.
    Ecto.Adapters.SQL.Sandbox.mode(Claper.Repo, {:shared, self()})

    on_exit(&TokenEndpoint.delete_response/0)

    {:ok, token_endpoint: start_token_endpoint(), app_base: start_app_server()}
  end

  test "a 200 token response without an id token is a 401 and leaks no token", %{
    app_base: app_base,
    token_endpoint: token_endpoint
  } do
    start_provider(token_endpoint, %{
      slug: "noid",
      client_id: "noid-client",
      # The misconfiguration behind such a response: "openid" was removed.
      scope: "email profile",
      jwks: %{"keys" => [%{"kty" => "oct", "k" => "c2VjcmVjeQ"}]}
    })

    TokenEndpoint.put_response(%{
      "access_token" => "SECRET_ACCESS_TOKEN",
      "token_type" => "Bearer",
      "refresh_token" => "SECRET_REFRESH_TOKEN",
      "expires_in" => 3600
    })

    {%{"state" => state}, cookie} = start_sign_in(app_base, "noid")
    {response, log} = finish_sign_in(app_base, "noid", state, cookie)

    assert match?(%Req.Response{status: 401}, response),
           "expected a handled failure (401), got #{response.status}: " <>
             "a 500 means that the controller crashed on the token response"

    assert response.body =~ "Authentication failed: the provider rejected the sign-in"

    # Proves that the log was captured and that the handled failure path ran.
    assert log =~ "OIDC authentication failed: :no_id_token"
    refute log =~ "CaseClauseError"

    for output <- [response.body, log] do
      refute output =~ "SECRET_ACCESS_TOKEN"
      refute output =~ "SECRET_REFRESH_TOKEN"
      refute output =~ "Oidcc.Token"
    end
  end

  test "a 200 token response without an access token is a 401 and leaks no token", %{
    app_base: app_base,
    token_endpoint: token_endpoint
  } do
    key = JOSE.JWK.generate_key({:rsa, 2048})
    {_, public_key} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()

    start_provider(token_endpoint, %{
      slug: "noaccess",
      client_id: "noaccess-client",
      scope: "openid email profile",
      jwks: %{"keys" => [Map.put(public_key, "kid", "noaccess-key")]}
    })

    {%{"state" => state, "nonce" => nonce}, cookie} = start_sign_in(app_base, "noaccess")

    # Valid in every respect: a token that oidcc rejects would be a handled error
    # already, and would never reach the clause under test.
    now = System.system_time(:second)

    id_token =
      sign(key, "noaccess-key", %{
        "iss" => @issuer,
        "aud" => "noaccess-client",
        "sub" => "noaccess-user",
        "nonce" => nonce,
        "iat" => now,
        "exp" => now + 3600
      })

    TokenEndpoint.put_response(%{"token_type" => "Bearer", "id_token" => id_token})

    {response, log} = finish_sign_in(app_base, "noaccess", state, cookie)

    assert match?(%Req.Response{status: 401}, response),
           "expected a handled failure (401), got #{response.status}: " <>
             "a 500 means that the controller crashed on the token response"

    assert response.body =~ "Authentication failed: the provider rejected the sign-in"

    # Only an accepted id token gets this tag: a rejected one is logged under the
    # tag of its own error.
    assert log =~ "OIDC authentication failed: :incomplete_token_response"
    refute log =~ "CaseClauseError"

    for output <- [response.body, log] do
      refute output =~ id_token
      refute output =~ "SECRET_ACCESS_TOKEN"
      refute output =~ "SECRET_REFRESH_TOKEN"
      refute output =~ "Oidcc.Token"
    end
  end

  # Returns the query of the authorization URL and the session cookie.
  defp start_sign_in(app_base, slug) do
    sign_in = http_get("#{app_base}/users/auth/#{slug}")
    assert sign_in.status == 302, "expected 302 from /users/auth/#{slug}, got #{sign_in.status}"

    [location] = Req.Response.get_header(sign_in, "location")
    [set_cookie | _] = Req.Response.get_header(sign_in, "set-cookie")
    [cookie | _] = String.split(set_cookie, ";")

    {URI.decode_query(URI.parse(location).query), cookie}
  end

  # Returns the response of the callback and what was logged meanwhile.
  defp finish_sign_in(app_base, slug, state, cookie) do
    callback_query = URI.encode_query(%{code: "abc", state: state})

    with_log(fn ->
      response =
        http_get("#{app_base}/users/auth/#{slug}/callback?#{callback_query}", [{"cookie", cookie}])

      # A crash report is written after the response is sent: wait for it inside
      # the capture, or a leak would go unnoticed.
      Process.sleep(1500)
      response
    end)
  end

  defp sign(key, kid, claims) do
    key
    |> JOSE.JWT.sign(%{"alg" => "RS256", "kid" => kid}, claims)
    |> JOSE.JWS.compact()
    |> elem(1)
  end

  # The redirect to the provider must be observed, not followed.
  defp http_get(url, headers \\ []) do
    {:ok, response} =
      Req.get(url, headers: headers, redirect: false, retry: false, receive_timeout: 30_000)

    response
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

  defp start_app_server do
    start_supervised!(
      {Plug.Cowboy,
       scheme: :http,
       plug: {ClaperWeb.Endpoint, []},
       options: [ip: {127, 0, 0, 1}, port: 0, ref: @app_server_ref]}
    )

    "http://127.0.0.1:#{:ranch.get_port(@app_server_ref)}"
  end

  defp start_provider(token_endpoint, %{slug: slug, client_id: client_id} = attrs) do
    {:ok, provider} =
      Oidc.create_provider(%{
        name: "NoIdToken SSO",
        slug: slug,
        issuer: @issuer,
        client_id: client_id,
        client_secret: "noid-secret",
        scope: attrs.scope,
        redirect_uri: "http://localhost:4000/users/auth/#{slug}/callback"
      })

    adapter_config = %{token_endpoint: token_endpoint, jwks: attrs.jwks}

    {:ok, pid} =
      DynamicSupervisor.start_child(
        WorkerSupervisor,
        {Oidcc.ProviderConfiguration.Worker,
         %{
           issuer: @issuer,
           name: WorkerSupervisor.worker_name(slug),
           backoff_type: :random_exponential,
           provider_configuration_opts: %{
             request_opts: %{http_adapter: {StubHttpAdapter, adapter_config}}
           }
         }}
      )

    on_exit(fn -> DynamicSupervisor.terminate_child(WorkerSupervisor, pid) end)

    wait_until_loaded(provider, 20)
  end

  defp wait_until_loaded(_provider, 0), do: flunk("the provider configuration was never loaded")

  defp wait_until_loaded(provider, attempts) do
    case Oidcc.ClientContext.from_configuration_worker(
           WorkerSupervisor.worker_name(provider.slug),
           provider.client_id,
           provider.client_secret
         ) do
      {:ok, _client_context} ->
        :ok

      {:error, :provider_not_ready} ->
        Process.sleep(100)
        wait_until_loaded(provider, attempts - 1)
    end
  end
end
