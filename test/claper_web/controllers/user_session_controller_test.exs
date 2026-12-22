defmodule ClaperWeb.UserSessionControllerTest do
  use ClaperWeb.ConnCase, async: false

  import Claper.AccountsFixtures

  alias Claper.Accounts.Oidc
  alias Claper.Settings

  setup do
    %{user: user_fixture()}
  end

  describe "GET /users/log_in" do
    test "renders log in page", %{conn: conn} do
      conn = get(conn, ~p"/users/log_in")
      response = html_response(conn, 200)
      assert response =~ "Email address"
    end

    test "redirects if already logged in", %{conn: conn, user: user} do
      conn = conn |> log_in_user(user) |> get(~p"/users/log_in")
      assert redirected_to(conn) == "/events"
    end

    test "logs the user back in to the page they came from", %{conn: conn, user: user} do
      conn = get(conn, ~p"/users/log_in?#{[return_to: "/e/abcd1234"]}")

      conn =
        post(conn, ~p"/users/log_in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/e/abcd1234"
    end

    test "ignores a return path pointing at another host", %{conn: conn, user: user} do
      conn = get(conn, ~p"/users/log_in?#{[return_to: "https://evil.example.com/phish"]}")

      conn =
        post(conn, ~p"/users/log_in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/events"
    end

    test "ignores a protocol relative return path", %{conn: conn, user: user} do
      conn = get(conn, ~p"/users/log_in?#{[return_to: "//evil.example.com/phish"]}")

      conn =
        post(conn, ~p"/users/log_in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/events"
    end

    test "ignores a return path holding a tab", %{conn: conn, user: user} do
      conn = get(conn, ~p"/users/log_in?#{[return_to: "/\t/evil.example.com/phish"]}")

      refute get_session(conn, :user_return_to)

      conn =
        post(conn, ~p"/users/log_in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/events"
    end

    test "ignores a return path holding an escaped tab", %{conn: conn, user: user} do
      conn = get(conn, ~p"/users/log_in?#{[return_to: "/%09/evil.example.com/phish"]}")

      refute get_session(conn, :user_return_to)

      conn =
        post(conn, ~p"/users/log_in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/events"
    end
  end

  describe "GET /users/log_in with the stored disable_password_login switch" do
    test "hides the password form when disabled and a provider is stored", %{conn: conn} do
      provider = stored_provider(%{})
      {:ok, _} = Settings.set("disable_password_login", "true")

      response = conn |> get(~p"/users/log_in") |> html_response(200)

      refute response =~ "type=\"password\""
      refute response =~ "href=\"/users/reset_password\""
      refute response =~ "href=\"/users/register\""
      assert response =~ "href=\"/users/auth/#{provider.slug}\""
    end

    test "keeps the password form when the switch is on but no provider is stored", %{
      conn: conn
    } do
      {:ok, _} = Settings.set("disable_password_login", "true")

      response = conn |> get(~p"/users/log_in") |> html_response(200)

      assert response =~ "Email address"
    end

    test "keeps the password form when the switch is off", %{conn: conn} do
      stored_provider(%{})
      {:ok, _} = Settings.set("disable_password_login", "false")

      response = conn |> get(~p"/users/log_in") |> html_response(200)

      assert response =~ "Email address"
    end
  end

  describe "POST /users/log_in with the stored disable_password_login switch" do
    test "redirects to the first stored provider, in position order", %{conn: conn, user: user} do
      stored_provider(%{name: "Second", issuer: "https://second.invalid", position: 2})
      first = stored_provider(%{name: "First", issuer: "https://first.invalid", position: 1})
      {:ok, _} = Settings.set("disable_password_login", "true")

      conn =
        post(conn, ~p"/users/log_in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/users/auth/#{first.slug}"
      refute get_session(conn, :user_token)
    end
  end

  describe "POST /users/log_in" do
    setup do
      email_confirmation = Application.get_env(:claper, :email_confirmation)
      on_exit(fn -> Application.put_env(:claper, :email_confirmation, email_confirmation) end)
      :ok
    end

    test "shows the invalid credentials error in the visitor's language", %{
      conn: conn,
      user: user
    } do
      conn =
        conn
        |> put_req_header("accept-language", "de")
        |> post(~p"/users/log_in", %{
          "user" => %{"email" => user.email, "password" => "wrong password"}
        })

      assert html_response(conn, 200) =~ "Ungültige E-Mail-Adresse oder ungültiges Passwort"
    end

    test "asks unconfirmed users to confirm their account in their language", %{
      conn: conn,
      user: user
    } do
      Application.put_env(:claper, :email_confirmation, true)

      conn =
        conn
        |> put_req_header("accept-language", "de")
        |> post(~p"/users/log_in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert html_response(conn, 200) =~ "Sie müssen Ihr Konto bestätigen"
      refute get_session(conn, :user_token)
    end
  end

  describe "the provider marked for the login redirect" do
    setup do
      email_confirmation = Application.get_env(:claper, :email_confirmation)
      Application.put_env(:claper, :email_confirmation, false)
      on_exit(fn -> Application.put_env(:claper, :email_confirmation, email_confirmation) end)
      :ok
    end

    test "receives the visitor of the login page, ahead of the first active one", %{conn: conn} do
      marked = marked_provider_in_second_position()

      conn = get(conn, ~p"/users/log_in")

      assert redirected_to(conn) == "/users/auth/#{marked.slug}"
    end

    test "is needed for the login page to redirect", %{conn: conn} do
      stored_provider(%{})

      conn = get(conn, ~p"/users/log_in")

      assert html_response(conn, 200) =~ "Email address"
      assert get_resp_header(conn, "location") == []
    end

    test "does not redirect while it is inactive", %{conn: conn} do
      provider = stored_provider(%{active: false, auto_redirect_login: true})
      assert Oidc.get_provider!(provider.id).auto_redirect_login

      conn = get(conn, ~p"/users/log_in")

      assert html_response(conn, 200) =~ "Email address"
      assert get_resp_header(conn, "location") == []
    end

    test "does not swallow the error of a failed password login", %{conn: conn, user: user} do
      stored_provider(%{auto_redirect_login: true})

      conn =
        post(conn, ~p"/users/log_in", %{
          "user" => %{"email" => user.email, "password" => "wrong password"}
        })

      assert html_response(conn, 200) =~ "Invalid email or password"
      assert get_resp_header(conn, "location") == []
      refute get_session(conn, :user_token)
    end

    test "leaves a valid password login working", %{conn: conn, user: user} do
      stored_provider(%{auto_redirect_login: true})

      conn =
        post(conn, ~p"/users/log_in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/events"
      assert get_session(conn, :user_token)
    end

    test "receives a password login attempt when password login is disabled", %{
      conn: conn,
      user: user
    } do
      marked = marked_provider_in_second_position()
      {:ok, _} = Settings.set("disable_password_login", "true")

      conn =
        post(conn, ~p"/users/log_in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert redirected_to(conn) == "/users/auth/#{marked.slug}"
      refute get_session(conn, :user_token)
    end

    test "?local=1 renders the login form instead of redirecting to the marked provider", %{
      conn: conn
    } do
      marked = marked_provider_in_second_position()

      local_conn = get(conn, ~p"/users/log_in?local=1")

      assert html_response(local_conn, 200) =~ "Email address"
      assert get_resp_header(local_conn, "location") == []

      # Positive control: the same stored data still redirects without the parameter.
      assert redirected_to(get(conn, ~p"/users/log_in")) == "/users/auth/#{marked.slug}"
    end

    # No configuration worker runs for the provider, so the controller gives up
    # after its own wait of about two seconds.
    test "the provider failure page links to the local form", %{conn: conn} do
      provider = stored_provider(%{})

      conn = get(conn, ~p"/users/auth/#{provider.slug}")

      assert html_response(conn, 503) =~ "/users/log_in?local=1"
    end
  end

  describe "DELETE /users/log_out" do
    test "logs the user out", %{conn: conn, user: user} do
      conn = conn |> log_in_user(user) |> delete(~p"/users/log_out")
      assert redirected_to(conn) == "/"
      refute get_session(conn, :user_token)
    end

    test "succeeds even if the user is not logged in", %{conn: conn} do
      conn = delete(conn, ~p"/users/log_out")
      assert redirected_to(conn) == "/"
      refute get_session(conn, :user_token)
    end
  end

  defp marked_provider_in_second_position do
    stored_provider(%{name: "First", issuer: "https://first.invalid", position: 1})

    stored_provider(%{
      name: "Marked",
      issuer: "https://marked.invalid",
      position: 2,
      auto_redirect_login: true
    })
  end

  defp stored_provider(attrs) do
    {:ok, provider} =
      Oidc.create_provider(
        Map.merge(
          %{
            name: "Google",
            issuer: "https://issuer.invalid",
            client_id: "client-id",
            client_secret: "client-secret",
            redirect_uri: "http://localhost:4000/users/auth/google/callback"
          },
          attrs
        )
      )

    provider
  end
end
