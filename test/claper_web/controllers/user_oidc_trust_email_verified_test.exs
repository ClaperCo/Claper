defmodule ClaperWeb.UserOidcTrustEmailVerifiedTest do
  use Claper.DataCase, async: false

  import Claper.AccountsFixtures

  alias Claper.Accounts
  alias Claper.Accounts.Oidc
  alias ClaperWeb.UserOidcAuth

  @issuer "https://issuer.example"

  defp provider_attrs(attrs) do
    Map.merge(
      %{
        name: "Corp SSO",
        issuer: "https://corp.example",
        client_id: "corp-client",
        client_secret: "corp-secret",
        redirect_uri: "https://claper.example/users/auth/corp-sso/callback"
      },
      attrs
    )
  end

  defp stored_provider(attrs) do
    {:ok, provider} = attrs |> provider_attrs() |> Oidc.create_provider()
    Oidc.get_provider!(provider.id)
  end

  defp token, do: %{id_token: "id-token", access_token: "access-token", refresh_token: ""}

  defp claims(extra) do
    Map.merge(
      %{
        "sub" => "sub-1",
        "iss" => @issuer,
        "exp" => 4_102_444_800,
        "email" => "person@example.com"
      },
      extra
    )
  end

  defp attrs_for(provider, extra_claims) do
    UserOidcAuth.identity_attrs(provider, token(), claims(extra_claims))
  end

  defp authenticate(attrs) do
    Accounts.authenticate_oidc_identity(attrs, fn token ->
      send(self(), {:oidc_confirmation_token, token})
      "https://claper.test/users/auth/confirm/#{token}"
    end)
  end

  describe "identity_attrs/3" do
    test "a trusted provider propagates a true claim" do
      provider = stored_provider(%{trust_email_verified: true})

      assert attrs_for(provider, %{"email_verified" => true}).email_verified == true
    end

    test "a trusted provider does not make up an absent or false claim" do
      provider = stored_provider(%{trust_email_verified: true})

      assert attrs_for(provider, %{}).email_verified == false
      assert attrs_for(provider, %{"email_verified" => false}).email_verified == false
    end

    test "only the boolean true counts as a verified claim" do
      provider = stored_provider(%{trust_email_verified: true})

      for value <- ["true", 1, nil] do
        assert attrs_for(provider, %{"email_verified" => value}).email_verified == false
      end
    end

    test "a provider that is not trusted never propagates the claim" do
      provider = stored_provider(%{trust_email_verified: false})

      assert attrs_for(provider, %{"email_verified" => true}).email_verified == false
    end
  end

  describe "first sign-in" do
    setup :use_test_mailer

    test "a trusted provider asserting the claim signs in without a confirmation" do
      provider = stored_provider(%{trust_email_verified: true})

      assert {:ok, identity} =
               provider |> attrs_for(%{"email_verified" => true}) |> authenticate()

      assert identity.verified_at
      assert identity.user.email == "person@example.com"
      refute_received {:oidc_confirmation_token, _}

      stored = Accounts.get_oidc_user_by_issuer_and_sub(@issuer, "sub-1")
      assert stored.id == identity.id
      assert stored.verified_at
    end

    test "a provider that is not trusted still emails a confirmation" do
      provider = stored_provider(%{trust_email_verified: false})

      assert {:confirmation_sent, secret} =
               provider |> attrs_for(%{"email_verified" => true}) |> authenticate()

      assert_received {:oidc_confirmation_token, token}
      assert Accounts.get_oidc_user_by_issuer_and_sub(@issuer, "sub-1") == nil

      assert {:ok, identity} = Accounts.confirm_oidc_identity(token, secret)
      assert identity.verified_at
    end

    test "a trusted provider omitting the claim still emails a confirmation" do
      assert_confirmation_required(%{})
    end

    test "a trusted provider denying the claim still emails a confirmation" do
      assert_confirmation_required(%{"email_verified" => false})
    end
  end

  describe "first sign-in onto an existing local account" do
    setup :use_test_mailer

    # Red if the `attrs[:email_verified] == true` branch goes back to
    # `create_verified_oidc_identity` for an existing account, that is if
    # `is_nil(get_user_by_email(email))` is removed.
    test "a trusted verified claim does not bind a new identity to an existing account" do
      victim = user_fixture(%{email: "victim@example.com"})
      provider = stored_provider(%{trust_email_verified: true})

      assert {:confirmation_sent, secret} =
               provider
               |> attrs_for(%{
                 "sub" => "attacker-sub",
                 "email" => victim.email,
                 "email_verified" => true
               })
               |> authenticate()

      assert_received {:oidc_confirmation_token, token}
      assert Accounts.get_oidc_user_by_issuer_and_sub(@issuer, "attacker-sub") == nil
      assert Accounts.get_all_oidc_users_by_email(victim.email) == []

      # Linking stays possible, with proof of mailbox ownership.
      assert {:ok, _identity} = Accounts.confirm_oidc_identity(token, secret)

      identity = Accounts.get_oidc_user_by_issuer_and_sub(@issuer, "attacker-sub")
      assert identity.user_id == victim.id
      assert identity.verified_at
    end

    test "a trusted verified claim on a fresh address still creates the identity directly" do
      provider = stored_provider(%{trust_email_verified: true})

      assert {:ok, identity} =
               provider
               |> attrs_for(%{
                 "sub" => "fresh-sub",
                 "email" => "fresh@example.com",
                 "email_verified" => true
               })
               |> authenticate()

      assert identity.verified_at
      assert identity.user.email == "fresh@example.com"
      refute_received {:oidc_confirmation_token, _}
    end

    test "an untrusted provider still requires the emailed confirmation for an existing account" do
      victim = user_fixture(%{email: "victim@example.com"})
      provider = stored_provider(%{trust_email_verified: false})

      assert {:confirmation_sent, _secret} =
               provider
               |> attrs_for(%{"email" => victim.email, "email_verified" => true})
               |> authenticate()

      assert_received {:oidc_confirmation_token, _token}
      assert Accounts.get_oidc_user_by_issuer_and_sub(@issuer, "sub-1") == nil
      assert Accounts.get_all_oidc_users_by_email(victim.email) == []
    end
  end

  # config/runtime.exs replaces the test adapter with the one MAIL_TRANSPORT selects.
  defp use_test_mailer(_context) do
    mailer_config = Application.get_env(:claper, Claper.Mailer)
    Application.put_env(:claper, Claper.Mailer, adapter: Swoosh.Adapters.Test)
    on_exit(fn -> Application.put_env(:claper, Claper.Mailer, mailer_config) end)
  end

  defp assert_confirmation_required(extra_claims) do
    provider = stored_provider(%{trust_email_verified: true})

    assert {:confirmation_sent, secret} = provider |> attrs_for(extra_claims) |> authenticate()
    assert_received {:oidc_confirmation_token, token}
    assert Accounts.get_oidc_user_by_issuer_and_sub(@issuer, "sub-1") == nil

    assert {:ok, identity} = Accounts.confirm_oidc_identity(token, secret)
    assert Accounts.get_oidc_user_by_issuer_and_sub(@issuer, "sub-1").id == identity.id
  end
end
