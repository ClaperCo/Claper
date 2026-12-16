defmodule ClaperWeb.UserOidcClaimMappingTest do
  use Claper.DataCase, async: false

  alias Claper.Accounts
  alias Claper.Accounts.Oidc
  alias Claper.Accounts.Oidc.Provider
  alias ClaperWeb.UserOidcAuth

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

  defp stored_provider(attrs \\ %{}) do
    {:ok, provider} = attrs |> provider_attrs() |> Oidc.create_provider()
    Oidc.get_provider!(provider.id)
  end

  defp token, do: %{id_token: "id-token", access_token: "access-token", refresh_token: ""}

  defp claims(extra) do
    Map.merge(
      %{"sub" => "sub-1", "iss" => "https://issuer.example", "exp" => 4_102_444_800},
      extra
    )
  end

  @mapped %{claim_roles: "groups", claim_organization: "org_claim", claim_photo_url: "picture"}

  describe "identity_attrs/3" do
    test "a provider mapping fills the three properties" do
      provider = stored_provider(@mapped)

      attrs =
        UserOidcAuth.identity_attrs(
          provider,
          token(),
          claims(%{
            "groups" => "admins",
            "org_claim" => "Acme",
            "picture" => "https://img.example/a.png"
          })
        )

      assert attrs.roles == "admins"
      assert attrs.organization == "Acme"
      assert attrs.photo_url == "https://img.example/a.png"
      assert attrs.sub == "sub-1"
      assert attrs.issuer == "https://issuer.example"
      # groups is read straight from the token, not through the mapping.
      assert attrs.groups == ["admins"]
    end

    test "a provider without a mapping reads none of the three properties" do
      unmapped = stored_provider()
      assert unmapped.claim_mappings == %{}

      mapped =
        stored_provider(%{
          name: "Mapped SSO",
          issuer: "https://mapped.example",
          claim_roles: "groups",
          claim_organization: "organization",
          claim_photo_url: "picture"
        })

      claims =
        claims(%{
          "groups" => "admins",
          "organization" => "Acme",
          "picture" => "https://img.example/a.png",
          "roles" => "owner",
          "photo_url" => "https://img.example/b.png"
        })

      attrs = UserOidcAuth.identity_attrs(unmapped, token(), claims)
      assert attrs.roles == nil
      assert attrs.organization == nil
      assert attrs.photo_url == nil

      # Positive control: the same claims are readable once a mapping names them.
      mapped_attrs = UserOidcAuth.identity_attrs(mapped, token(), claims)
      assert mapped_attrs.roles == "admins"
      assert mapped_attrs.organization == "Acme"
      assert mapped_attrs.photo_url == "https://img.example/a.png"
    end

    test "a mapped claim the token does not carry stays nil" do
      provider = stored_provider(@mapped)

      attrs = UserOidcAuth.identity_attrs(provider, token(), claims(%{"groups" => "admins"}))

      assert attrs.roles == "admins"
      assert attrs.organization == nil
      assert attrs.photo_url == nil
    end

    test "a blank claim name that reached the database reads nothing" do
      provider =
        Repo.insert!(%Provider{
          name: "Blank SSO",
          slug: "blank-sso",
          issuer: "https://blank.example",
          client_id: "blank-client",
          client_secret: "blank-secret",
          redirect_uri: "https://claper.example/users/auth/blank-sso/callback",
          claim_mappings: %{"roles" => "   "}
        })

      provider = Oidc.get_provider!(provider.id)
      assert provider.claim_mappings == %{"roles" => "   "}

      attrs = UserOidcAuth.identity_attrs(provider, token(), claims(%{"   " => "admins"}))
      assert attrs.roles == nil
    end
  end

  describe "provider changeset" do
    test "a provider created without a mapping stores an empty one" do
      assert stored_provider().claim_mappings == %{}
    end

    test "the three claim fields compose the map" do
      assert stored_provider(%{claim_roles: "groups"}).claim_mappings == %{"roles" => "groups"}

      full =
        stored_provider(Map.merge(%{name: "Full SSO", issuer: "https://full.example"}, @mapped))

      assert full.claim_mappings == %{
               "roles" => "groups",
               "organization" => "org_claim",
               "photo_url" => "picture"
             }
    end

    test "a claim field is trimmed and a blank one is left out" do
      provider = stored_provider(%{claim_roles: "  groups ", claim_photo_url: "   "})
      assert provider.claim_mappings == %{"roles" => "groups"}
    end

    test "an unknown property is refused" do
      assert {:error, changeset} =
               Oidc.create_provider(provider_attrs(%{claim_mappings: %{"bogus" => "x"}}))

      assert %{claim_mappings: ["unknown property bogus"]} = errors_on(changeset)
    end

    test "a blank claim name is refused" do
      assert {:error, changeset} =
               Oidc.create_provider(provider_attrs(%{claim_mappings: %{"roles" => "  "}}))

      assert %{claim_mappings: ["the claim name for roles cannot be blank"]} =
               errors_on(changeset)
    end

    test "a nil claim name is refused" do
      assert {:error, changeset} =
               Oidc.create_provider(provider_attrs(%{claim_mappings: %{"roles" => nil}}))

      assert %{claim_mappings: ["the claim name for roles must be a string"]} =
               errors_on(changeset)
    end

    test "a valid map is stored as given" do
      provider = stored_provider(%{claim_mappings: %{"photo_url" => "avatar"}})
      assert provider.claim_mappings == %{"photo_url" => "avatar"}
    end

    test "an update without the claim fields keeps the stored mapping" do
      provider = stored_provider(%{claim_roles: "groups", claim_photo_url: "picture"})

      assert {:ok, _provider} = Oidc.update_provider(provider, %{client_secret: "rotated"})

      updated = Oidc.get_provider!(provider.id)
      assert updated.client_secret == "rotated"
      assert updated.claim_mappings == %{"roles" => "groups", "photo_url" => "picture"}
    end

    test "clearing the three claim fields removes the mapping" do
      provider = stored_provider(@mapped)

      assert {:ok, _provider} =
               Oidc.update_provider(provider, %{
                 "claim_roles" => "",
                 "claim_organization" => "",
                 "claim_photo_url" => ""
               })

      assert Oidc.get_provider!(provider.id).claim_mappings == %{}
    end
  end

  describe "a mapped claim the provider sends as a list" do
    # config/runtime.exs replaces the test adapter with the one MAIL_TRANSPORT selects.
    setup do
      mailer_config = Application.get_env(:claper, Claper.Mailer)
      Application.put_env(:claper, Claper.Mailer, adapter: Swoosh.Adapters.Test)
      on_exit(fn -> Application.put_env(:claper, Claper.Mailer, mailer_config) end)
    end

    @listed %{claim_roles: "groups", claim_organization: "org_claim", claim_photo_url: "pictures"}

    defp listed_claims(groups) do
      claims(%{
        "email" => "listed@example.com",
        "groups" => groups,
        "org_claim" => ["Acme", " Corp "],
        "pictures" => ["https://img.example/a.png"]
      })
    end

    defp authenticate(attrs) do
      Accounts.authenticate_oidc_identity(attrs, fn token ->
        send(self(), {:oidc_confirmation_token, token})
        "https://claper.test/users/auth/confirm/#{token}"
      end)
    end

    test "is joined with commas in the identity attributes" do
      provider = stored_provider(%{claim_roles: "groups"})

      attrs =
        UserOidcAuth.identity_attrs(provider, token(), claims(%{"groups" => ["admin", "user"]}))

      assert attrs.roles == "admin,user"
    end

    test "a new account confirms and stores the joined values" do
      provider = stored_provider(@listed)
      attrs = UserOidcAuth.identity_attrs(provider, token(), listed_claims(["admin", "user"]))

      assert {:confirmation_sent, secret} = authenticate(attrs)
      assert_received {:oidc_confirmation_token, token}
      assert {:ok, identity} = Accounts.confirm_oidc_identity(token, secret)
      assert identity.verified_at

      stored = Accounts.get_oidc_user_by_issuer_and_sub("https://issuer.example", "sub-1")
      assert stored.id == identity.id
      assert stored.roles == "admin,user"
      assert stored.organization == "Acme,Corp"
      assert stored.photo_url == "https://img.example/a.png"
    end

    test "an already-linked verified account is updated, not rejected" do
      provider = stored_provider(@listed)

      first_attrs =
        UserOidcAuth.identity_attrs(provider, token(), listed_claims(["admin", "user"]))

      assert {:confirmation_sent, secret} = authenticate(first_attrs)
      assert_received {:oidc_confirmation_token, token}
      assert {:ok, identity} = Accounts.confirm_oidc_identity(token, secret)
      assert identity.verified_at

      second_attrs =
        UserOidcAuth.identity_attrs(provider, token(), listed_claims(["editor", " viewer "]))

      assert {:ok, updated} =
               Accounts.authenticate_oidc_identity(second_attrs, fn _token ->
                 flunk("a verified binding must not ask for confirmation")
               end)

      refute_received {:oidc_confirmation_token, _}
      assert updated.id == identity.id

      stored = Accounts.get_oidc_user_by_issuer_and_sub("https://issuer.example", "sub-1")
      assert stored.roles == "editor,viewer"
      assert stored.organization == "Acme,Corp"
      assert stored.photo_url == "https://img.example/a.png"
    end
  end

  describe "a mapped value longer than the old 255-character column limit" do
    # config/runtime.exs replaces the test adapter with the one MAIL_TRANSPORT selects.
    setup do
      mailer_config = Application.get_env(:claper, Claper.Mailer)
      Application.put_env(:claper, Claper.Mailer, adapter: Swoosh.Adapters.Test)
      on_exit(fn -> Application.put_env(:claper, Claper.Mailer, mailer_config) end)
    end

    # 50 * 5 + 49 = 299 characters, i.e. over the old varchar(255) limit.
    @long_value Enum.join(List.duplicate("admin", 50), ",")

    defp long_claims(value) do
      claims(%{"email" => "long@example.com", "long_roles" => value})
    end

    defp authenticate_long(attrs) do
      Accounts.authenticate_oidc_identity(attrs, fn token ->
        send(self(), {:oidc_confirmation_token, token})
        "https://claper.test/users/auth/confirm/#{token}"
      end)
    end

    test "a new account confirms and stores a mapped claim longer than the old column limit" do
      provider = stored_provider(%{claim_roles: "long_roles"})
      attrs = UserOidcAuth.identity_attrs(provider, token(), long_claims(@long_value))

      assert String.length(attrs.roles) == 299

      assert {:confirmation_sent, secret} = authenticate_long(attrs)
      assert_received {:oidc_confirmation_token, token}

      # Before the fix this returned :error, shown as an invalid or expired link.
      assert {:ok, identity} = Accounts.confirm_oidc_identity(token, secret)

      stored = Accounts.get_oidc_user_by_issuer_and_sub("https://issuer.example", "sub-1")
      assert stored.id == identity.id
      refute stored.roles == nil
      assert stored.roles == @long_value
    end

    test "an already-linked verified account is updated with a mapped claim longer than the old column limit" do
      provider = stored_provider(%{claim_roles: "long_roles"})

      assert {:confirmation_sent, secret} =
               authenticate_long(
                 UserOidcAuth.identity_attrs(provider, token(), long_claims("admin"))
               )

      assert_received {:oidc_confirmation_token, token}
      assert {:ok, identity} = Accounts.confirm_oidc_identity(token, secret)
      assert identity.verified_at

      long = UserOidcAuth.identity_attrs(provider, token(), long_claims(@long_value))
      assert String.length(long.roles) == 299

      # Before the fix this returned {:error, :invalid_user}.
      assert {:ok, updated} =
               Accounts.authenticate_oidc_identity(long, fn _token ->
                 flunk("a verified binding must not ask for confirmation")
               end)

      stored = Accounts.get_oidc_user_by_issuer_and_sub("https://issuer.example", "sub-1")
      assert updated.id == identity.id
      assert stored.id == identity.id
      assert stored.roles == @long_value
    end

    test "a value of exactly 255 characters, the old limit, is still accepted" do
      value = String.duplicate("a", 255)
      provider = stored_provider(%{claim_roles: "long_roles"})

      assert {:confirmation_sent, secret} =
               authenticate_long(
                 UserOidcAuth.identity_attrs(provider, token(), long_claims(value))
               )

      assert_received {:oidc_confirmation_token, token}
      assert {:ok, _identity} = Accounts.confirm_oidc_identity(token, secret)

      assert Accounts.get_oidc_user_by_issuer_and_sub("https://issuer.example", "sub-1").roles ==
               value
    end

    test "a multi-byte value of 400 bytes and 200 characters is still accepted" do
      value = String.duplicate("é", 200)
      assert byte_size(value) == 400
      assert String.length(value) == 200

      provider = stored_provider(%{claim_roles: "long_roles"})

      assert {:confirmation_sent, secret} =
               authenticate_long(
                 UserOidcAuth.identity_attrs(provider, token(), long_claims(value))
               )

      assert_received {:oidc_confirmation_token, token}
      assert {:ok, _identity} = Accounts.confirm_oidc_identity(token, secret)

      assert Accounts.get_oidc_user_by_issuer_and_sub("https://issuer.example", "sub-1").roles ==
               value
    end
  end
end
