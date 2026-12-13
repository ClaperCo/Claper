defmodule ClaperWeb.AccountCreationLinkTest do
  @moduledoc """
  The "Create account" link points at `/users/register`, a route
  `ClaperWeb.UserRegistrationController` blocks when
  `Claper.Accounts.account_creation_allowed?/0` is false. The three templates that
  render the link — the login, confirmation and reset password pages — read the
  account creation switch at render time, so these tests pin the link to the STORED
  value (the `global_configs` row), the only source of the switch: the environment is
  no longer read, so each test sets it to the opposite value to prove it is ignored.

  `async: false` on purpose: these tests write rows in `global_configs`, which the
  whole application reads.
  """
  use ClaperWeb.ConnCase, async: false

  alias Claper.Settings

  @register_link ~s(href="/users/register")

  # The three pages that render the link.
  @paths ["/users/log_in", "/users/confirm", "/users/reset_password"]

  setup do
    enable_account_creation = Application.get_env(:claper, :enable_account_creation)
    oidc = Application.get_env(:claper, :oidc)

    on_exit(fn ->
      Application.put_env(:claper, :enable_account_creation, enable_account_creation)
      Application.put_env(:claper, :oidc, oidc)
    end)

    # Password login stays usable and no OIDC provider is active, so the only
    # variable under test is the account creation switch.
    Application.put_env(
      :claper,
      :oidc,
      Keyword.merge(oidc, enabled: false, disable_password_login: false)
    )

    {:ok, _} = Settings.set("disable_password_login", "false")
    Settings.clear("enable_account_creation")

    :ok
  end

  describe "the Create account link follows the stored enable_account_creation row" do
    for path <- @paths do
      test "is hidden on #{path} when the row is false even though the environment is true", %{
        conn: conn
      } do
        Application.put_env(:claper, :enable_account_creation, true)
        {:ok, _} = Settings.set("enable_account_creation", "false")

        response = conn |> get(unquote(path)) |> html_response(200)

        refute response =~ @register_link
      end

      test "is shown on #{path} when the row is true even though the environment is false", %{
        conn: conn
      } do
        Application.put_env(:claper, :enable_account_creation, false)
        {:ok, _} = Settings.set("enable_account_creation", "true")

        response = conn |> get(unquote(path)) |> html_response(200)

        assert response =~ @register_link
      end
    end
  end

  test "the register route is blocked exactly when the link is hidden", %{conn: conn} do
    Application.put_env(:claper, :enable_account_creation, true)
    {:ok, _} = Settings.set("enable_account_creation", "false")

    assert redirected_to(get(conn, "/users/register")) == "/"
  end

  describe "the Create account link follows the password login coupling" do
    test "is hidden on the confirmation and reset password pages once password login is disabled",
         %{conn: conn} do
      {:ok, _} = Settings.set("enable_account_creation", "true")

      # Control: while password login is usable, both pages render the link.
      assert conn |> get("/users/confirm") |> html_response(200) =~ @register_link
      assert conn |> get("/users/reset_password") |> html_response(200) =~ @register_link

      # The anti-lockout guard needs a usable provider, hence `enabled: true`.
      Application.put_env(
        :claper,
        :oidc,
        Keyword.merge(Application.get_env(:claper, :oidc),
          enabled: true,
          disable_password_login: false
        )
      )

      {:ok, _} = Settings.set("disable_password_login", "true")

      refute conn |> get("/users/confirm") |> html_response(200) =~ @register_link
      refute conn |> get("/users/reset_password") |> html_response(200) =~ @register_link
    end
  end
end
