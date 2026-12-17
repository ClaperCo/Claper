defmodule Claper.Accounts.OidcProviderSettingsTest do
  use Claper.DataCase, async: false

  alias Claper.Accounts.Oidc
  alias Claper.Accounts.Oidc.Provider

  defp provider_attrs(attrs) do
    Map.merge(
      %{
        name: "Google",
        issuer: "https://issuer.example",
        client_id: "client-id",
        client_secret: "client-secret",
        redirect_uri: "http://localhost:4000/users/auth/google/callback"
      },
      attrs
    )
  end

  defp stored_provider(attrs \\ %{}) do
    {:ok, provider} = attrs |> provider_attrs() |> Oidc.create_provider()
    Oidc.get_provider!(provider.id)
  end

  defp other_provider(attrs \\ %{}) do
    stored_provider(Map.merge(%{name: "Other", issuer: "https://other.example"}, attrs))
  end

  describe "trust_email_verified" do
    test "is off by default" do
      assert stored_provider().trust_email_verified == false
    end

    test "is independent per provider" do
      first = stored_provider(%{trust_email_verified: true})
      second = other_provider(%{trust_email_verified: false})
      third = stored_provider(%{name: "Third", issuer: "https://third.example"})
      {:ok, _third} = Oidc.update_provider(third, %{trust_email_verified: true})

      assert Oidc.get_provider!(first.id).trust_email_verified == true
      assert Oidc.get_provider!(second.id).trust_email_verified == false
      assert Oidc.get_provider!(third.id).trust_email_verified == true
    end
  end

  describe "auto_redirect_login" do
    test "is off by default" do
      assert stored_provider().auto_redirect_login == false
    end

    test "updating a provider with the flag takes it away from the other one" do
      first = stored_provider(%{auto_redirect_login: true})
      second = other_provider()
      assert first.auto_redirect_login == true

      assert {:ok, _second} = Oidc.update_provider(second, %{auto_redirect_login: true})

      assert Oidc.get_provider!(first.id).auto_redirect_login == false
      assert Oidc.get_provider!(second.id).auto_redirect_login == true
    end

    test "creating a provider with the flag takes it away from the other one" do
      first = stored_provider(%{auto_redirect_login: true})
      assert first.auto_redirect_login == true

      assert {:ok, second} =
               Oidc.create_provider(
                 provider_attrs(%{
                   name: "Other",
                   issuer: "https://other.example",
                   auto_redirect_login: true
                 })
               )

      assert Oidc.get_provider!(first.id).auto_redirect_login == false
      assert Oidc.get_provider!(second.id).auto_redirect_login == true
    end

    test "a refused write leaves the flag where it was" do
      first = stored_provider(%{auto_redirect_login: true})
      second = other_provider()

      assert {:error, %Ecto.Changeset{}} =
               Oidc.update_provider(second, %{auto_redirect_login: true, name: ""})

      assert Oidc.get_provider!(first.id).auto_redirect_login == true
      assert Oidc.get_provider!(second.id).auto_redirect_login == false
    end

    test "the database refuses a second flagged provider" do
      stored_provider(%{auto_redirect_login: true})

      # Repo.insert!/1 turns the unique violation of an undeclared constraint into
      # Ecto.ConstraintError, whose message names the index.
      assert_raise Ecto.ConstraintError, ~r/oidc_providers_auto_redirect_login_index/, fn ->
        Repo.insert!(%Provider{
          name: "Bypass",
          slug: "bypass",
          issuer: "https://bypass.example",
          client_id: "bypass-client",
          client_secret: "bypass-secret",
          redirect_uri: "https://claper.example/users/auth/bypass/callback",
          claim_mappings: %{},
          auto_redirect_login: true
        })
      end
    end

    test "a flag committed by another transaction is reported as a changeset error" do
      stored_provider(%{auto_redirect_login: true})
      other = other_provider()

      # Replays the race window: the other row's true appears after the clearing step,
      # which Oidc.update_provider/2 would run first, so the write is issued without it.
      assert {:error, changeset} =
               other
               |> Oidc.change_provider(%{auto_redirect_login: true})
               |> Repo.insert_or_update()

      assert {"is already enabled on another provider", _} =
               changeset.errors[:auto_redirect_login]
    end
  end

  describe "auto_redirect_provider/0" do
    test "returns the marked provider only while it is active" do
      other_provider()
      marked = stored_provider(%{auto_redirect_login: true})
      assert Oidc.auto_redirect_provider().id == marked.id

      assert {:ok, _marked} = Oidc.update_provider(marked, %{active: false})

      assert Oidc.get_provider!(marked.id).auto_redirect_login == true
      assert Oidc.auto_redirect_provider() == nil
    end
  end

  describe "login_redirect_provider/0" do
    test "prefers the marked provider over the first active one" do
      other_provider(%{position: 1})
      marked = stored_provider(%{position: 2, auto_redirect_login: true})

      assert Oidc.login_redirect_provider().id == marked.id
    end

    test "falls back to the first active provider in position order" do
      stored_provider(%{position: 2})
      first = other_provider(%{position: 1})

      assert Oidc.login_redirect_provider().id == first.id
    end

    test "returns nil when there is no provider" do
      assert Oidc.login_redirect_provider() == nil
    end
  end
end
