defmodule ClaperWeb.UserOidcGroupsTest do
  use Claper.DataCase, async: false

  alias Claper.Accounts
  alias Claper.Accounts.Oidc
  alias Claper.Accounts.Oidc.Groups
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

  # A call that raises fails its test, so each case below also asserts that nothing raises.
  describe "Groups.normalize/1" do
    test "nil reads nil" do
      assert Groups.normalize(nil) == nil
    end

    test "a string becomes a one-element list" do
      assert Groups.normalize("admins") == ["admins"]
    end

    test "a string is trimmed" do
      assert Groups.normalize("  admins  ") == ["admins"]
    end

    test "a string is not split" do
      assert Groups.normalize("admins,staff") == ["admins,staff"]
    end

    test "a blank string reads nil" do
      assert Groups.normalize("") == nil
      assert Groups.normalize("   ") == nil
    end

    test "a list of strings is returned unchanged, in order" do
      assert Groups.normalize(["admin", "user"]) == ["admin", "user"]
      assert Groups.normalize(["user", "admin", "user"]) == ["user", "admin", "user"]
    end

    test "the elements of a list are trimmed and the blank ones dropped" do
      assert Groups.normalize([" admin ", "", "  ", "user  "]) == ["admin", "user"]
    end

    test "the non-string elements of a list are dropped and every string is kept" do
      assert Groups.normalize(["admin", 1]) == ["admin"]

      assert Groups.normalize([1, "admin", nil, true, ["x"], %{"a" => "b"}, "user"]) ==
               ["admin", "user"]
    end

    test "a list with nothing left reads an empty list" do
      assert Groups.normalize([]) == []
      assert Groups.normalize([1, 2]) == []
      assert Groups.normalize(["", "  "]) == []
    end

    test "an improper list does not raise" do
      assert Groups.normalize(["admin" | 1]) == ["admin"]
    end

    test "an integer reads nil" do
      assert Groups.normalize(42) == nil
    end

    test "a float reads nil" do
      assert Groups.normalize(4.2) == nil
    end

    test "an atom reads nil" do
      assert Groups.normalize(:admin) == nil
      assert Groups.normalize(true) == nil
      assert Groups.normalize(false) == nil
    end

    test "a map reads nil" do
      assert Groups.normalize(%{"admin" => true}) == nil
      assert Groups.normalize(%{}) == nil
    end

    test "a tuple, a pid, a function, a reference and a bitstring read nil" do
      for value <- [{"admin"}, self(), fn -> "admin" end, make_ref(), <<1::size(1)>>] do
        assert Groups.normalize(value) == nil
      end
    end
  end

  describe "a groups claim the provider sends as a string" do
    # config/runtime.exs replaces the test adapter with the one MAIL_TRANSPORT selects.
    setup do
      mailer_config = Application.get_env(:claper, Claper.Mailer)
      Application.put_env(:claper, Claper.Mailer, adapter: Swoosh.Adapters.Test)
      on_exit(fn -> Application.put_env(:claper, Claper.Mailer, mailer_config) end)
    end

    defp groups_attrs(provider, groups) do
      UserOidcAuth.identity_attrs(
        provider,
        token(),
        claims(%{"email" => "groups@example.com", "groups" => groups})
      )
    end

    defp confirm_new_account(attrs) do
      assert {:confirmation_sent, secret} =
               Accounts.authenticate_oidc_identity(attrs, fn token ->
                 send(self(), {:oidc_confirmation_token, token})
                 "https://claper.test/users/auth/confirm/#{token}"
               end)

      assert_received {:oidc_confirmation_token, token}
      assert {:ok, identity} = Accounts.confirm_oidc_identity(token, secret)
      assert identity.verified_at
      identity
    end

    defp sign_in_again(attrs) do
      assert {:ok, updated} =
               Accounts.authenticate_oidc_identity(attrs, fn _token ->
                 flunk("a verified binding must not ask for confirmation")
               end)

      refute_received {:oidc_confirmation_token, _}
      updated
    end

    defp stored_identity,
      do: Accounts.get_oidc_user_by_issuer_and_sub("https://issuer.example", "sub-1")

    test "a new account confirms and stores it as a one-element list" do
      attrs = groups_attrs(stored_provider(), "admins")
      assert attrs.groups == ["admins"]

      identity = confirm_new_account(attrs)

      stored = stored_identity()
      assert stored.id == identity.id
      assert stored.groups == ["admins"]
    end

    test "an already-linked verified account is updated, not rejected" do
      provider = stored_provider()
      identity = provider |> groups_attrs("admins") |> confirm_new_account()

      second_attrs = groups_attrs(provider, "staff")
      assert second_attrs.groups == ["staff"]

      updated = sign_in_again(second_attrs)
      assert updated.id == identity.id
      assert stored_identity().groups == ["staff"]
    end

    test "a claim that is neither a string nor a list stores nil for a new account" do
      attrs = groups_attrs(stored_provider(), 42)
      assert attrs.groups == nil

      identity = confirm_new_account(attrs)

      stored = stored_identity()
      assert stored.id == identity.id
      assert stored.groups == nil
    end

    test "a claim that is neither a string nor a list clears the groups of a linked account" do
      provider = stored_provider()
      identity = provider |> groups_attrs("admins") |> confirm_new_account()
      assert stored_identity().groups == ["admins"]

      updated = provider |> groups_attrs(42) |> sign_in_again()
      assert updated.id == identity.id
      assert stored_identity().groups == nil
    end

    test "a mixed list stores its strings" do
      attrs = groups_attrs(stored_provider(), ["admin", 1])
      assert attrs.groups == ["admin"]

      identity = confirm_new_account(attrs)

      stored = stored_identity()
      assert stored.id == identity.id
      assert stored.groups == ["admin"]
    end

    test "a list of strings is still stored unchanged" do
      attrs = groups_attrs(stored_provider(), ["admin", "user"])
      assert attrs.groups == ["admin", "user"]

      confirm_new_account(attrs)
      assert stored_identity().groups == ["admin", "user"]
    end

    test "a token without the claim still reads nil" do
      attrs =
        UserOidcAuth.identity_attrs(
          stored_provider(),
          token(),
          claims(%{"email" => "groups@example.com"})
        )

      assert attrs.groups == nil
    end
  end

  test "the groups of an identity are still stored as an array of strings" do
    assert Oidc.User.__schema__(:type, :groups) == {:array, :string}
  end
end
