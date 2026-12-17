defmodule ClaperWeb.AdminLive.SettingsLiveTest do
  use ClaperWeb.ConnCase

  import Phoenix.LiveViewTest
  import Claper.AccountsFixtures

  alias Claper.Accounts
  alias Claper.Settings

  test "a demoted administrator cannot enable LTI from an open settings page", %{conn: conn} do
    for name <- ["user", "admin"] do
      _ = Accounts.get_role_by_name(name) || elem(Accounts.create_role(%{name: name}), 1)
    end

    user = confirmed_user_fixture()
    {:ok, admin} = Accounts.assign_role(user, "admin")
    {:ok, view, _} = conn |> log_in_user(admin) |> live(~p"/admin/settings")
    {:ok, _} = Settings.set("lti_enabled", "false")
    {:ok, _} = Accounts.assign_role(admin, "user")

    view |> form("#lti-settings-form", %{"lti_enabled" => "true"}) |> render_submit()
    refute Settings.lti_enabled?()
  end

  test "an administrator saves the authentication settings to the database", %{conn: conn} do
    for name <- ["user", "admin"] do
      _ = Accounts.get_role_by_name(name) || elem(Accounts.create_role(%{name: name}), 1)
    end

    user = confirmed_user_fixture()
    {:ok, admin} = Accounts.assign_role(user, "admin")
    {:ok, view, _} = conn |> log_in_user(admin) |> live(~p"/admin/settings")

    view
    |> form("#authentication-settings-form", %{
      "disable_password_login" => "true",
      "enable_account_creation" => "false"
    })
    |> render_submit()

    assert Settings.get("disable_password_login") == "true"
    assert Settings.get("enable_account_creation") == "false"
  end

  test "a demoted administrator cannot save the authentication settings", %{conn: conn} do
    for name <- ["user", "admin"] do
      _ = Accounts.get_role_by_name(name) || elem(Accounts.create_role(%{name: name}), 1)
    end

    user = confirmed_user_fixture()
    {:ok, admin} = Accounts.assign_role(user, "admin")
    {:ok, _} = Settings.set("disable_password_login", "false")
    {:ok, _} = Settings.set("enable_account_creation", "true")
    {:ok, view, _} = conn |> log_in_user(admin) |> live(~p"/admin/settings")
    {:ok, _} = Accounts.assign_role(admin, "user")

    view
    |> form("#authentication-settings-form", %{
      "disable_password_login" => "true",
      "enable_account_creation" => "false"
    })
    |> render_submit()

    assert Settings.get("disable_password_login") == "false"
    assert Settings.get("enable_account_creation") == "true"
  end

  test "the settings screen warns that an OIDC administrator is needed before disabling password login",
       %{conn: conn} do
    for name <- ["user", "admin"] do
      _ = Accounts.get_role_by_name(name) || elem(Accounts.create_role(%{name: name}), 1)
    end

    user = confirmed_user_fixture()
    {:ok, admin} = Accounts.assign_role(user, "admin")
    {:ok, _} = Settings.set("disable_password_login", "false")
    {:ok, view, _} = conn |> log_in_user(admin) |> live(~p"/admin/settings")

    assert render(view) =~
             "Before turning this on, make sure an OIDC account you control already has the admin role, or nobody will be able to administer this instance."
  end

  test "regular users cannot open global settings", %{conn: conn} do
    user = confirmed_user_fixture()
    assert {:error, {:redirect, _}} = conn |> log_in_user(user) |> live(~p"/admin/settings")
  end
end
