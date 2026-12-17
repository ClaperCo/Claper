defmodule Claper.OidcStubHttpAdapter do
  @moduledoc """
  In-process HTTP transport for `oidcc`: serves a discovery document and a JWKS
  without any network, so a configuration worker can be genuinely loaded in tests.

  The adapter config overrides the values of the discovery document:

      {Claper.OidcStubHttpAdapter, %{}}
      {Claper.OidcStubHttpAdapter, %{token_endpoint: "https://127.0.0.1:1/token"}}

  The document's `issuer` must equal the issuer of the worker.
  """
  @behaviour :oidcc_http_adapter

  @discovery_document %{
    issuer: "https://stub.example",
    authorization_endpoint: "https://stub.example/authorize",
    token_endpoint: "https://127.0.0.1:1/token",
    jwks_uri: "https://stub.example/jwks",
    scopes_supported: ["openid", "email"],
    response_types_supported: ["code"],
    subject_types_supported: ["public"],
    id_token_signing_alg_values_supported: ["RS256"]
  }

  @impl true
  def request(_method, {url, _headers}, _http_options, _request_options, config) do
    document =
      if url |> IO.iodata_to_binary() |> String.contains?("/jwks") do
        jwks()
      else
        Map.merge(@discovery_document, config)
      end

    # Charlists, as httpc returns them: oidcc does not find a binary header name.
    headers = [{~c"content-type", ~c"application/json"}]

    {:ok, {{~c"HTTP/1.1", 200, ~c"OK"}, headers, Jason.encode!(document)}}
  end

  # RSA generation is slow, so the key is generated once per run.
  defp jwks do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        jwk = JOSE.JWK.generate_key({:rsa, 2048}) |> JOSE.JWK.to_map() |> elem(1)
        jwks = %{"keys" => [jwk]}
        :persistent_term.put(__MODULE__, jwks)
        jwks

      jwks ->
        jwks
    end
  end
end
