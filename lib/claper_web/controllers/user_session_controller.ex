defmodule ClaperWeb.UserSessionController do
  use ClaperWeb, :controller

  alias Claper.Accounts
  alias Claper.Accounts.Oidc
  alias ClaperWeb.UserAuth

  # The escape hatch from the redirect below: when the marked provider cannot serve,
  # its failure page links here, so the visitor reaches the login page instead of
  # looping back to that provider.
  def new(conn, %{"local" => local}) when local in ["1", "true"], do: render_login(conn, nil)

  def new(conn, params) do
    conn = maybe_store_return_to(conn, params)

    case Oidc.auto_redirect_provider() do
      nil -> render_login(conn, nil)
      provider -> redirect(conn, to: "/users/auth/#{provider.slug}")
    end
  end

  # A page that sends a visitor here can name where to send them back to, the
  # same session key `UserAuth.log_in_user/3` already reads for LTI launches.
  defp maybe_store_return_to(conn, %{"return_to" => return_to}) when is_binary(return_to) do
    if local_path?(return_to) do
      put_session(conn, :user_return_to, return_to)
    else
      conn
    end
  end

  defp maybe_store_return_to(conn, _params), do: conn

  # The characters `Phoenix.Controller.redirect/2` refuses in a local path. A
  # path holding one of them reaches `redirect(to: ...)` and raises there, so it
  # must not make it into the session in the first place.
  @unsafe_local_path_chars ["\\", "/%09", "/\t"]

  # Only same origin paths, so a crafted link cannot turn the login form into
  # an open redirect or crash the login it is attached to.
  defp local_path?(path) do
    String.starts_with?(path, "/") and not String.starts_with?(path, "//") and
      not String.contains?(path, @unsafe_local_path_chars)
  end

  # Password login is off: go to the marked provider, else to the first active one.
  defp redirect_to_first_provider(conn) do
    case Oidc.login_redirect_provider() do
      nil -> render_login(conn, nil)
      provider -> redirect(conn, to: "/users/auth/#{provider.slug}")
    end
  end

  defp render_login(conn, error_message) do
    render(conn, "new.html",
      error_message: error_message,
      oidc_providers: Oidc.list_active_providers(),
      password_login_disabled: Oidc.password_login_disabled?()
    )
  end

  # def create(conn, %{"user" => %{"email" => email}} = _user_params) do
  #  Accounts.deliver_magic_link(email, &url(~p"/users/magic/#{&1}"))

  #  conn
  #  |> redirect(to: ~p"/users/register/confirm?#{[%{email: email}]}")
  # end
  def create(conn, %{"user" => user_params}) do
    if Oidc.password_login_disabled?() do
      redirect_to_first_provider(conn)
    else
      do_create(conn, user_params)
    end
  end

  defp do_create(conn, user_params) do
    %{"email" => email, "password" => password} = user_params

    if user = Accounts.get_user_by_email_and_password(email, password) do
      if Application.get_env(:claper, :email_confirmation) and !user.confirmed_at do
        render_login(
          conn,
          gettext(
            "You need to confirm your account before logging in. Please check your email for confirmation instructions."
          )
        )
      else
        UserAuth.log_in_user(conn, user, user_params)
      end
    else
      render_login(conn, gettext("Invalid email or password"))
    end
  end

  def delete(conn, _params) do
    conn
    |> UserAuth.log_out_user()
  end
end
