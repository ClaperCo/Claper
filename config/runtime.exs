import Config
import Claper.ConfigHelpers

config_dir = System.get_env("CONFIG_DIR", "/run/secrets")

database_url =
  get_var_from_path_or_env(
    config_dir,
    "DATABASE_URL",
    "postgres://claper:claper@localhost:5432/postgres"
  )

db_ssl = get_var_from_path_or_env(config_dir, "DB_SSL", "false") |> String.to_existing_atom()

# Listen IP supports IPv4 and IPv6 addresses.
listen_ip =
  (
    str = get_var_from_path_or_env(config_dir, "LISTEN_IP") || "0.0.0.0"

    case :inet.parse_address(String.to_charlist(str)) do
      {:ok, ip_addr} ->
        ip_addr

      {:error, reason} ->
        raise "Invalid LISTEN_IP '#{str}' error: #{inspect(reason)}"
    end
  )

port = get_int_from_path_or_env(config_dir, "PORT", "4000")

secret_key_base = get_var_from_path_or_env(config_dir, "SECRET_KEY_BASE", nil)

if System.get_env("MIX_ENV") == "prod" or Application.get_env(:claper, :server, false) do
  case secret_key_base do
    nil ->
      raise "SECRET_KEY_BASE configuration option is required. See https://docs.claper.co/configuration.html#production-docker"

    key when byte_size(key) < 32 ->
      raise "SECRET_KEY_BASE must be at least 32 bytes long. See https://docs.claper.co/configuration.html#production-docker"

    _ ->
      nil
  end
end

base_url = get_var_from_path_or_env(config_dir, "BASE_URL", "http://localhost:4000")

if System.get_env("MIX_ENV") == "prod" or Application.get_env(:claper, :server, false) do
  case base_url do
    nil ->
      raise "BASE_URL configuration option is required. See https://docs.claper.co/configuration.html#production-docker"

    _ ->
      nil
  end
end

base_url = URI.parse(base_url)

if System.get_env("MIX_ENV") == "prod" or Application.get_env(:claper, :server, false) do
  if base_url.scheme not in ["http", "https"] do
    raise "BASE_URL must start with `http` or `https`. Currently configured as `#{System.get_env("BASE_URL")}`"
  end
end

max_file_size = get_int_from_path_or_env(config_dir, "MAX_FILE_SIZE_MB", 15)

# Fallback only: the effective value is Claper.Settings.enable_account_creation?/0.
# This environment value applies while no `enable_account_creation` row exists in
# `global_configs`; Claper.Settings.seed_defaults/0 records it there at boot. Once
# the row exists the database wins, and the administrator changes the value from
# /admin/settings.
enable_account_creation =
  get_var_from_path_or_env(config_dir, "ENABLE_ACCOUNT_CREATION", "true")
  |> String.to_existing_atom()

email_confirmation =
  get_var_from_path_or_env(config_dir, "EMAIL_CONFIRMATION", "false")
  |> String.to_existing_atom()

pool_size = get_int_from_path_or_env(config_dir, "POOL_SIZE", 10)
queue_target = get_int_from_path_or_env(config_dir, "QUEUE_TARGET", 5_000)

storage = get_var_from_path_or_env(config_dir, "PRESENTATION_STORAGE", "local")
if storage not in ["local", "s3"], do: raise("Invalid PRESENTATION_STORAGE value #{storage}")

s3_access_key_id = get_var_from_path_or_env(config_dir, "S3_ACCESS_KEY_ID")
s3_secret_access_key = get_var_from_path_or_env(config_dir, "S3_SECRET_ACCESS_KEY")
s3_region = get_var_from_path_or_env(config_dir, "S3_REGION")
s3_bucket = get_var_from_path_or_env(config_dir, "S3_BUCKET")

if storage == "s3" and
     not Enum.all?([s3_access_key_id, s3_secret_access_key, s3_region, s3_bucket]) do
  raise(
    "S3_ACCESS_KEY_ID, S3_SECRET_ACCESS_KEY, S3_REGION and S3_BUCKET required when PRESENTATION_STORAGE=s3"
  )
end

s3_scheme = get_var_from_path_or_env(config_dir, "S3_SCHEME")
s3_host = get_var_from_path_or_env(config_dir, "S3_HOST")
s3_port = get_var_from_path_or_env(config_dir, "S3_PORT")

if storage == "s3" do
  if !!s3_scheme and !s3_host, do: "S3_HOST required if S3_SCHEME is set"
  if !s3_scheme and !!s3_host, do: "S3_SCHEME required if S3_HOST is set"
end

s3_public_url =
  get_var_from_path_or_env(
    config_dir,
    "S3_PUBLIC_URL",
    if(s3_scheme && s3_host,
      do: s3_scheme <> s3_host <> if(s3_port, do: ":#{s3_port}", else: ""),
      else: "https://#{s3_bucket}.s3.#{s3_region}.amazonaws.com"
    )
  )

remote_ip_proxies =
  get_var_from_path_or_env(config_dir, "REMOTE_IP_PROXIES", "")
  |> String.split(",")
  |> Enum.map(&String.trim/1)
  |> Enum.reject(&(&1 == ""))

remote_ip_headers =
  get_var_from_path_or_env(
    config_dir,
    "REMOTE_IP_HEADERS",
    "forwarded,x-forwarded-for,x-client-ip,x-real-ip"
  )
  |> String.split(",")
  |> Enum.map(&String.trim/1)
  |> Enum.reject(&(&1 == ""))

same_site_cookie = get_var_from_path_or_env(config_dir, "SAME_SITE_COOKIE", "Lax")

secure_cookie =
  get_var_from_path_or_env(config_dir, "SECURE_COOKIE", "false") |> String.to_existing_atom()

oidc_issuer = get_var_from_path_or_env(config_dir, "OIDC_ISSUER", "https://accounts.google.com")

oidc_client_id = get_var_from_path_or_env(config_dir, "OIDC_CLIENT_ID", nil)
oidc_client_secret = get_var_from_path_or_env(config_dir, "OIDC_CLIENT_SECRET", nil)
oidc_scopes = get_var_from_path_or_env(config_dir, "OIDC_SCOPES", "openid email profile")
oidc_provider_name = get_var_from_path_or_env(config_dir, "OIDC_PROVIDER_NAME", "OpenID Connect")
oidc_logo_url = get_var_from_path_or_env(config_dir, "OIDC_LOGO_URL", "/images/icons/openid.png")

oidc_auto_redirect_login =
  get_var_from_path_or_env(config_dir, "OIDC_AUTO_REDIRECT_LOGIN", "false")
  |> String.to_existing_atom()

# Linking a first OIDC sign-in to an existing account by email requires the user
# to confirm an emailed link unless the provider's email_verified claim is trusted.
# Only enable for providers that really verify every address (e.g. Google).
oidc_trust_email_verified =
  get_var_from_path_or_env(config_dir, "OIDC_TRUST_EMAIL_VERIFIED", "false")
  |> String.trim()
  |> String.downcase() == "true"

oidc_property_mappings =
  get_var_from_path_or_env(config_dir, "OIDC_PROPERTY_MAPPINGS", nil)
  |> case do
    nil ->
      nil

    mappings ->
      String.split(mappings, ",")
      |> Enum.map(&String.split(&1, ":"))
      |> Enum.into(%{}, fn [key, value] -> {key, value} end)
  end

oidc_enabled =
  Enum.all?([oidc_client_id, oidc_client_secret], fn value ->
    is_binary(value) and String.trim(value) != ""
  end)

# Fallback only for the raw administrator intent: this environment value applies
# while no `disable_password_login` row exists in `global_configs`;
# Claper.Settings.seed_defaults/0 records it there at boot. Once the row exists the
# database wins, and the administrator changes the value from /admin/settings.
# Do not read this key directly: the effective decision must always go through
# Claper.Accounts.Oidc.password_login_disabled?/0, which additionally requires
# Claper.Accounts.Oidc.any_provider_enabled?/0: at least one provider with
# `active == true` in the database, or `enabled: true` in the `:oidc` environment
# configuration. Otherwise the flag alone would lock everybody out, including the
# seeded default admin.
disable_password_login =
  get_var_from_path_or_env(config_dir, "DISABLE_PASSWORD_LOGIN", "false")
  |> String.to_existing_atom()

# `oidc_enabled` reads the environment only, and at boot time the database is not
# queried, so this message must claim nothing about the flag's effect. It states
# the trigger condition and the single path left for the flag to act.
if disable_password_login and not oidc_enabled do
  IO.warn(
    "DISABLE_PASSWORD_LOGIN=true, but OIDC_CLIENT_ID / OIDC_CLIENT_SECRET are missing or " <>
      "blank, so OIDC is not enabled from the environment. Password login is then disabled " <>
      "only when the database holds at least one active OIDC provider."
  )
end

allow_unlink_external_provider =
  get_var_from_path_or_env(config_dir, "ALLOW_UNLINK_EXTERNAL_PROVIDER", "true")
  |> String.to_existing_atom()

logout_redirect_url = get_var_from_path_or_env(config_dir, "LOGOUT_REDIRECT_URL", nil)

normalize_url = fn
  nil ->
    nil

  value ->
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
end

terms_url = normalize_url.(get_var_from_path_or_env(config_dir, "TERMS_URL", nil))
privacy_url = normalize_url.(get_var_from_path_or_env(config_dir, "PRIVACY_URL", nil))

for {name, value} <- [{"TERMS_URL", terms_url}, {"PRIVACY_URL", privacy_url}],
    not is_nil(value) do
  case URI.parse(value) do
    %URI{scheme: scheme} when scheme in ["http", "https"] ->
      :ok

    _ ->
      raise "#{name} must start with `http` or `https`. Got `#{value}`"
  end
end

languages =
  get_var_from_path_or_env(config_dir, "LANGUAGES", "en,fr,es,it,de")
  |> String.split(",")
  |> Enum.map(&String.trim/1)

config :claper, :oidc,
  enabled: oidc_enabled,
  issuer: oidc_issuer,
  client_id: oidc_client_id,
  client_secret: oidc_client_secret,
  scopes: String.split(oidc_scopes, " "),
  provider_name: oidc_provider_name,
  logo_url: oidc_logo_url,
  property_mappings: oidc_property_mappings,
  auto_redirect_login: oidc_auto_redirect_login,
  disable_password_login: disable_password_login,
  trust_email_verified: oidc_trust_email_verified

if config_env() != :test do
  config :claper, Claper.Repo,
    url: database_url,
    ssl: db_ssl,
    ssl_opts: [
      verify: :verify_none
    ],
    prepare: :unnamed,
    pool_size: pool_size,
    queue_target: queue_target
end

config :claper, ClaperWeb.Endpoint,
  url: [scheme: base_url.scheme, host: base_url.host, path: base_url.path, port: base_url.port],
  base_url: base_url,
  http: [
    ip: listen_ip,
    port: port,
    transport_options: [max_connections: :infinity],
    protocol_options: [max_request_line_length: 8192, max_header_value_length: 8192]
  ],
  secret_key_base: secret_key_base,
  same_site_cookie: same_site_cookie,
  secure_cookie: secure_cookie

config :claper,
  enable_account_creation: enable_account_creation,
  email_confirmation: email_confirmation,
  allow_unlink_external_provider: allow_unlink_external_provider,
  logout_redirect_url: logout_redirect_url,
  languages: languages,
  remote_ip_proxies: remote_ip_proxies,
  remote_ip_headers: remote_ip_headers,
  terms_url: terms_url,
  privacy_url: privacy_url

config :claper, :presentations,
  max_file_size: max_file_size,
  storage: storage,
  s3_bucket: s3_bucket,
  resolution: get_var_from_path_or_env(config_dir, "GS_JPG_RESOLUTION", "300x300"),
  s3_public_url: s3_public_url

config :claper, :events,
  inactivity_days: get_int_from_path_or_env(config_dir, "EVENT_INACTIVITY_DAYS", 0)

config :claper, :mail,
  from: get_var_from_path_or_env(config_dir, "MAIL_FROM", "noreply@claper.co"),
  from_name: get_var_from_path_or_env(config_dir, "MAIL_FROM_NAME", "Claper")

config :claper, ClaperWeb.MailboxGuard,
  username: get_var_from_path_or_env(config_dir, "MAILBOX_USER", nil),
  password: get_var_from_path_or_env(config_dir, "MAILBOX_PASSWORD", nil),
  enabled:
    get_var_from_path_or_env(config_dir, "ENABLE_MAILBOX_ROUTE", "false")
    |> String.to_existing_atom()

case get_var_from_path_or_env(config_dir, "MAIL_TRANSPORT", "local") do
  "smtp" ->
    relay = get_var_from_path_or_env(config_dir, "SMTP_RELAY", nil)
    ssl = get_var_from_path_or_env(config_dir, "SMTP_SSL", "true")
    depth = get_int_from_path_or_env(config_dir, "SMTP_SSL_DEPTH", 2)

    server =
      get_var_from_path_or_env(config_dir, "SMTP_SSL_SERVER", relay)
      |> to_charlist()

    config :claper, Claper.Mailer,
      adapter: Swoosh.Adapters.SMTP,
      relay: relay,
      port: get_int_from_path_or_env(config_dir, "SMTP_PORT", 465),
      auth: get_var_from_path_or_env(config_dir, "SMTP_AUTH", "always"),
      username: get_var_from_path_or_env(config_dir, "SMTP_USERNAME", ""),
      password: get_var_from_path_or_env(config_dir, "SMTP_PASSWORD", ""),
      retries: get_int_from_path_or_env(config_dir, "SMTP_RETRIES", 1),
      no_mx_lookups: get_var_from_path_or_env(config_dir, "SMTP_NO_MX_LOOKUPS", "false"),
      ssl: ssl,
      sockopts:
        if(ssl == "true",
          do: [
            versions: [:"tlsv1.3", :"tlsv1.2"],
            verify: :verify_peer,
            cacerts: :public_key.cacerts_get(),
            depth: depth,
            server_name_indication: server
          ],
          else: []
        ),
      tls: get_var_from_path_or_env(config_dir, "SMTP_TLS", "if_available"),
      tls_options: [
        versions: [:"tlsv1.3", :"tlsv1.2"],
        verify: :verify_peer,
        cacerts: :public_key.cacerts_get(),
        depth: depth,
        server_name_indication: server
      ]

    config :swoosh, :api_client, false

  "postmark" ->
    config :claper, Claper.Mailer,
      adapter: Swoosh.Adapters.Postmark,
      api_key: get_var_from_path_or_env(config_dir, "POSTMARK_API_KEY", nil)

    config :swoosh, :api_client, Swoosh.ApiClient.Finch

  _ ->
    config :claper, Claper.Mailer, adapter: Swoosh.Adapters.Local
    config :swoosh, :api_client, false
end

config :ex_aws,
  access_key_id: s3_access_key_id,
  secret_access_key: s3_secret_access_key,
  region: s3_region,
  normalize_path: false

if s3_scheme && s3_host do
  config :ex_aws,
    s3: [scheme: s3_scheme, host: s3_host, port: s3_port]
end
