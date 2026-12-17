defmodule ClaperWeb.UserOidcAuth do
  @moduledoc """
    Plug for OpenID Connect authentication.

    A provider is addressed by its slug, so an instance can offer several of them
    at once: `/users/auth/google`, `/users/auth/entra`, and so on. Providers are
    stored in the database and managed from `/admin/oidc_providers`.
  """
  alias Claper.Accounts
  alias Claper.Accounts.Oidc
  alias Claper.Accounts.Oidc.ClaimMapping
  alias Claper.Accounts.Oidc.Groups
  alias Claper.Accounts.Oidc.Provider
  alias Claper.Accounts.Oidc.WorkerSupervisor
  alias ClaperWeb.UserAuth
  use ClaperWeb, :controller

  import Phoenix.Controller

  require Logger

  @session_slug :oidc_provider_slug
  @pending_key "oidc_pending_confirmation"
  @pending_provider_key :oidc_pending_provider_name

  defp generate_pkce_verifier do
    :crypto.strong_rand_bytes(32)
    |> Base.url_encode64(padding: false)
  end

  @doc false
  def new(conn, params) do
    case fetch_provider(conn, params) do
      {:ok, provider} ->
        case client_context(provider) do
          {:ok, client_context} ->
            pkce_verifier = generate_pkce_verifier()
            state = :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)
            nonce = :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)

            conn =
              conn
              |> put_session(:pkce_verifier, pkce_verifier)
              |> put_session(:oidc_state, state)
              |> put_session(:oidc_nonce, nonce)
              |> put_session(@session_slug, provider.slug)

            {:ok, redirect_uri} =
              Oidcc.Authorization.create_redirect_url(
                client_context,
                auth_opts(provider, pkce_verifier) |> Map.merge(%{state: state, nonce: nonce})
              )

            redirect(conn, external: Enum.join(redirect_uri, ""))

          {:error, reason} ->
            fail(conn, :service_unavailable, provider_unavailable(provider, reason))
        end

      {:error, reason} ->
        fail(conn, :bad_request, reason)
    end
  end

  @doc false
  def callback(conn, %{"code" => code, "state" => state} = params) do
    with {:ok, provider} <- fetch_provider(conn, params),
         :ok <- check_provider_session(conn, provider),
         :ok <- check_state(conn, state),
         {:ok, token} <- retrieve_token(conn, provider, code),
         {:ok, claims} <- maybe_enrich_claims(token.claims, token, provider) do
      conn
      |> clear_oidc_session()
      |> authenticate_identity(provider, identity_attrs(provider, token, claims))
    else
      {:error, reason} ->
        Logger.error("OIDC authentication failed: #{error_tag(reason)}")

        conn
        |> clear_oidc_session()
        |> fail(:unauthorized, reason)
    end
  end

  def callback(conn, %{"code" => _code} = _params) do
    conn
    |> clear_oidc_session()
    |> fail(:unauthorized, "missing state parameter")
  end

  def callback(conn, %{"error" => error} = _params) do
    conn
    |> clear_oidc_session()
    |> fail(:unauthorized, error)
  end

  @doc """
  Asks the user to open the emailed link that confirms a new OIDC sign-in.
  """
  def check_email(conn, _params) do
    if get_session(conn, @pending_key) do
      conn
      |> put_view(ClaperWeb.UserOidcView)
      |> render("check_email.html", provider_name: confirmation_provider_name(conn))
    else
      redirect(conn, to: ~p"/users/log_in")
    end
  end

  @doc """
  Shows the confirmation form for an emailed link. Opening the link never signs
  in by itself, so mail scanners that prefetch links cannot consume it.
  """
  def show_confirm(conn, %{"token" => token}) do
    if get_session(conn, @pending_key) do
      conn
      |> put_view(ClaperWeb.UserOidcView)
      |> render("confirm.html", token: token, provider_name: confirmation_provider_name(conn))
    else
      confirmation_failed(conn)
    end
  end

  @doc """
  Completes the sign-in when the emailed token and this browser's pending
  confirmation belong together.
  """
  def confirm(conn, %{"token" => token}) do
    case Accounts.confirm_oidc_identity(token, get_session(conn, @pending_key)) do
      {:ok, oidc_user} -> UserAuth.log_in_user(conn, oidc_user.user)
      :error -> confirmation_failed(conn)
    end
  end

  defp authenticate_identity(conn, provider, attrs) do
    case Accounts.authenticate_oidc_identity(attrs, &url(~p"/users/auth/confirm/#{&1}")) do
      {:ok, oidc_user} ->
        UserAuth.log_in_user(conn, oidc_user.user)

      {:confirmation_sent, browser_secret} ->
        conn
        |> put_session(@pending_key, browser_secret)
        |> put_session(@pending_provider_key, provider_name(provider))
        |> redirect(to: ~p"/users/auth/confirm")

      {:error, reason} ->
        authentication_failed(conn, provider, reason)
    end
  end

  defp authentication_failed(conn, provider, reason) do
    Logger.error("OIDC authentication failed: #{error_tag(reason)}")

    conn
    |> clear_oidc_session()
    |> put_status(:unauthorized)
    |> put_view(ClaperWeb.UserOidcView)
    |> render("error.html", message: failure_message(reason, provider))
  end

  defp failure_message(:missing_email, provider) do
    gettext(
      "%{provider} did not share an email address for your account. Ask your administrator to include the email claim for Claper.",
      provider: provider_name(provider)
    )
  end

  defp failure_message(:invalid_user, _provider),
    do: gettext("This account cannot sign in. Contact your administrator.")

  defp failure_message(_reason, provider),
    do:
      gettext("Signing in with %{provider} failed. Please try again.",
        provider: provider_name(provider)
      )

  defp confirmation_failed(conn) do
    conn
    |> put_status(:bad_request)
    |> put_view(ClaperWeb.UserOidcView)
    |> render("error.html",
      message:
        gettext(
          "This confirmation link is invalid, has expired, or was opened in a different browser. Sign in with %{provider} again from this browser.",
          provider: confirmation_provider_name(conn)
        )
    )
  end

  # Resolves the provider named in the URL.
  defp fetch_provider(_conn, %{"provider" => slug}) when is_binary(slug),
    do: database_provider(slug)

  defp database_provider(slug) do
    {:ok, Oidc.get_active_provider_by_slug!(slug)}
  rescue
    Ecto.NoResultsError -> {:error, "unknown or disabled provider: #{slug}"}
  end

  defp provider_scopes(%Provider{scope: scope}), do: String.split(scope || "", " ", trim: true)

  # A stored provider carries the redirect URI its admin registered. A blank one
  # falls back to the route of that provider.
  defp provider_redirect_uri(%Provider{slug: slug, redirect_uri: redirect_uri}) do
    case redirect_uri do
      value when is_binary(value) and value != "" -> value
      _ -> callback_url(slug)
    end
  end

  @doc """
  The URL Claper serves the authorization response of a stored provider on.
  """
  def callback_url(slug), do: "#{base_url()}/users/auth/#{slug}/callback"

  defp provider_name(%Provider{name: name}), do: name

  # The pages are reached after the OIDC session is cleared, so the provider is read back from the session.
  defp confirmation_provider_name(conn) do
    get_session(conn, @pending_provider_key) || gettext("your provider")
  end

  defp check_provider_session(conn, provider) do
    case get_session(conn, @session_slug) do
      nil -> :ok
      slug when slug == provider.slug -> :ok
      other -> {:error, "authorization was started for provider #{other}, not #{provider.slug}"}
    end
  end

  defp check_state(conn, state) do
    case get_session(conn, :oidc_state) do
      ^state -> :ok
      saved -> {:error, "state mismatch: received #{state}, saved #{inspect(saved)}"}
    end
  end

  defp retrieve_token(conn, provider, code) do
    pkce_verifier = get_session(conn, :pkce_verifier)
    nonce = get_session(conn, :oidc_nonce)

    with {:ok, client_context} <- client_context(provider) do
      case Oidcc.Token.retrieve(code, client_context, token_opts(provider, pkce_verifier, nonce)) do
        {:ok,
         %Oidcc.Token{
           id: %Oidcc.Token.Id{token: id_token, claims: claims},
           access: %Oidcc.Token.Access{token: access_token},
           refresh: refresh
         } = token} ->
          {:ok,
           %{
             token: token,
             id_token: id_token,
             access_token: access_token,
             refresh_token: format_refresh_token(refresh),
             claims: claims
           }}

        # A provider that answers 200 without an id token — an administrator who removed
        # the "openid" scope, a non-compliant or compromised one — comes back as
        # %Oidcc.Token{id: :none}, and one that omits the access token as
        # %Oidcc.Token{access: :none}. Neither shape may fall through the `case`: a
        # CaseClauseError reports the unmatched token struct itself, so the id token,
        # the access token and the refresh token would land in the log verbatim.
        {:ok, %Oidcc.Token{id: :none}} ->
          {:error, :no_id_token}

        {:ok, _other} ->
          {:error, :incomplete_token_response}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  # Fetch userinfo to fill in claims missing from the ID token (e.g. email on Authelia)
  defp maybe_enrich_claims(%{"email" => email} = claims, _token, _provider)
       when is_binary(email) do
    {:ok, claims}
  end

  defp maybe_enrich_claims(claims, token, provider) do
    with {:ok, client_context} <- client_context(provider) do
      retrieve_userinfo(claims, token, client_context)
    end
  end

  defp retrieve_userinfo(
         claims,
         _token,
         %{provider_configuration: %{userinfo_endpoint: :undefined}}
       ),
       do: {:ok, claims}

  defp retrieve_userinfo(claims, token, client_context) do
    case Oidcc.Userinfo.retrieve(
           token.token,
           client_context,
           %{preferred_auth_methods: [:client_secret_basic, :client_secret_post]}
         ) do
      {:ok, userinfo} ->
        # Verification must describe the email supplied by this same response.
        {:ok, Map.merge(userinfo, Map.drop(claims, ["email", "email_verified"]))}

      {:error, reason} ->
        Logger.error("OIDC userinfo retrieval failed: #{error_tag(reason)}")
        {:ok, claims}
    end
  end

  # Builds a client context for a provider. The configuration worker fetches its
  # discovery document asynchronously, so a request that arrives just after the
  # provider was enabled, or just after boot, can find it not ready yet; wait
  # briefly for it instead of failing the login outright.
  @context_attempts 10
  @context_delay_ms 200

  defp client_context(provider), do: client_context(provider, @context_attempts)

  defp client_context(provider, attempts) do
    case Oidcc.ClientContext.from_configuration_worker(
           WorkerSupervisor.worker_name(provider.slug),
           provider.client_id,
           provider.client_secret
         ) do
      {:ok, client_context} ->
        {:ok, patch_provider_configuration(client_context)}

      {:error, :provider_not_ready} when attempts > 1 ->
        Process.sleep(@context_delay_ms)
        client_context(provider, attempts - 1)

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Provider config overrides for broad compatibility:
  # - Disable request objects and PAR (Authelia compatibility)
  # - Ensure S256 PKCE is listed as supported (Entra ID compatibility)
  defp patch_provider_configuration(client_context) do
    provider_config = %{
      client_context.provider_configuration
      | request_parameter_supported: false,
        require_signed_request_object: false,
        pushed_authorization_request_endpoint: :undefined,
        require_pushed_authorization_requests: false,
        code_challenge_methods_supported: ["S256"]
    }

    %{client_context | provider_configuration: provider_config}
  end

  defp provider_unavailable(provider, reason) do
    Logger.error("OIDC provider #{provider.slug} is not available: #{error_tag(reason)}")

    "the provider #{provider.slug} is not available right now"
  end

  defp clear_oidc_session(conn) do
    conn
    |> delete_session(:pkce_verifier)
    |> delete_session(:oidc_state)
    |> delete_session(:oidc_nonce)
    |> delete_session(@session_slug)
  end

  defp fail(conn, status, message) do
    conn
    |> put_status(status)
    |> put_view(ClaperWeb.ErrorView)
    |> render("csrf_error.html", %{error: "Authentication failed: #{failure_detail(message)}"})
  end

  # A reason written by our own code is shown as it is; anything else becomes a
  # generic sentence. A raw oidcc term can embed the token struct, and a failure
  # page is not the place to publish an internal value.
  @doc false
  def failure_detail(message) when is_binary(message), do: message
  def failure_detail(_message), do: "the provider rejected the sign-in"

  # Error terms coming back from oidcc can carry a whole token struct
  # ({:none_alg_used, %Oidcc.Token{}}), and those structs have no redact flag: the
  # id token, the access token and the refresh token would land in the log verbatim.
  # Only the tag of an error is safe to write, never the value next to it, and a
  # term without a tag is not written at all.
  @doc false
  def error_tag(tag) when is_atom(tag), do: inspect(tag)
  def error_tag(text) when is_binary(text), do: text
  def error_tag(reason) when is_atom(elem(reason, 0)), do: inspect(elem(reason, 0))
  def error_tag(_reason), do: "unexpected error term"

  defp base_url do
    Application.get_env(:claper, ClaperWeb.Endpoint)[:base_url]
  end

  # Options for Oidcc.Authorization.create_redirect_url/2 (uses `scopes`)
  defp auth_opts(provider, pkce_verifier) do
    %{
      redirect_uri: provider_redirect_uri(provider),
      scopes: provider_scopes(provider),
      require_pkce: true,
      pkce_verifier: pkce_verifier
    }
  end

  # Options for :oidcc_token.retrieve/3 (uses `scope`)
  defp token_opts(provider, pkce_verifier, nonce) do
    %{
      redirect_uri: provider_redirect_uri(provider),
      scope: provider_scopes(provider),
      require_pkce: true,
      pkce_verifier: pkce_verifier,
      nonce: nonce,
      preferred_auth_methods: [:client_secret_basic, :client_secret_post]
    }
  end

  defp format_refresh_token(%Oidcc.Token.Refresh{token: token}) do
    token
  end

  defp format_refresh_token(:none) do
    ""
  end

  @doc false
  def identity_attrs(provider, token, claims) do
    mappings = provider.claim_mappings || %{}

    %{
      sub: claims["sub"],
      issuer: claims["iss"],
      name: claims["name"],
      first_name: claims["given_name"],
      last_name: claims["family_name"],
      email: claims["email"],
      # The claim only counts for a provider an administrator marked as trusting it: the
      # token decides, so a false or absent email_verified still emails a confirmation.
      email_verified: provider.trust_email_verified == true and claims["email_verified"] == true,
      provider: provider_name(provider),
      expires_at: claims["exp"] |> DateTime.from_unix!() |> DateTime.to_naive(),
      id_token: token.id_token,
      access_token: token.access_token,
      refresh_token: token.refresh_token,
      groups: Groups.normalize(claims["groups"]),
      roles: ClaimMapping.value(claims, mappings, "roles"),
      organization: ClaimMapping.value(claims, mappings, "organization"),
      photo_url: ClaimMapping.value(claims, mappings, "photo_url")
    }
  end
end
