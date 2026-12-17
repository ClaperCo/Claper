defmodule ClaperWeb.AdminLive.OidcProviderLiveTest do
  use ClaperWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Claper.Accounts.Oidc
  alias ClaperWeb.UserOidcAuth

  @secret "s3cr3t-value-never-rendered"

  defp provider_fixture(attrs \\ %{}) do
    {:ok, provider} =
      attrs
      |> Enum.into(%{
        name: "Acme",
        issuer: "https://acme.example",
        client_id: "acme-client",
        client_secret: @secret,
        redirect_uri: "https://claper.example/custom/callback"
      })
      |> Oidc.create_provider()

    provider
  end

  setup [:register_and_log_in_admin]

  describe "client secret" do
    test "the stored secret is never sent to the browser", %{conn: conn} do
      provider = provider_fixture()

      {:ok, view, html} = live(conn, ~p"/admin/oidc_providers/#{provider}/edit")

      refute html =~ @secret

      assert has_element?(
               view,
               "#provider-form input[name='provider[client_secret]'][type=password]"
             )

      refute has_element?(view, "#provider-form input[name='provider[client_secret]'][required]")
    end

    test "a blank secret keeps the stored one", %{conn: conn} do
      provider = provider_fixture()
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/#{provider}/edit")

      view
      |> form("#provider-form", %{"provider" => %{"name" => "Acme SSO", "client_secret" => ""}})
      |> render_submit()

      assert_redirect(view, ~p"/admin/oidc_providers")
      updated = Oidc.get_provider!(provider.id)
      assert updated.name == "Acme SSO"
      assert updated.client_secret == @secret
    end

    test "a typed secret replaces the stored one", %{conn: conn} do
      provider = provider_fixture()
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/#{provider}/edit")

      view
      |> form("#provider-form", %{"provider" => %{"client_secret" => "rotated"}})
      |> render_submit()

      assert_redirect(view, ~p"/admin/oidc_providers")
      assert Oidc.get_provider!(provider.id).client_secret == "rotated"
    end

    test "is required for a new provider", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/new")

      html =
        view
        |> form("#provider-form", %{
          "provider" => %{
            "name" => "Acme",
            "issuer" => "https://acme.example",
            "client_id" => "acme-client"
          }
        })
        |> render_submit()

      assert html =~ "can&#39;t be blank"
      assert Oidc.list_providers() == []
    end
  end

  describe "redirect URI" do
    test "a new provider gets the callback route of its slug", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/new")

      view
      |> form("#provider-form", %{
        "provider" => %{
          "name" => "Corp SSO",
          "issuer" => "https://corp.example",
          "client_id" => "corp-client",
          "client_secret" => @secret
        }
      })
      |> render_submit()

      assert_redirect(view, ~p"/admin/oidc_providers")
      [provider] = Oidc.list_providers()
      assert provider.slug == "corp-sso"
      assert provider.redirect_uri == UserOidcAuth.callback_url("corp-sso")
    end

    test "follows the slug while it holds the derived value", %{conn: conn} do
      provider = provider_fixture(%{redirect_uri: UserOidcAuth.callback_url("acme")})
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/#{provider}/edit")

      view
      |> form("#provider-form", %{"provider" => %{"slug" => "acme-sso"}})
      |> render_submit()

      assert Oidc.get_provider!(provider.id).redirect_uri ==
               UserOidcAuth.callback_url("acme-sso")
    end

    test "an edited redirect URI is kept when the slug changes", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/new")

      view
      |> form("#provider-form", %{
        "provider" => %{"redirect_uri" => "https://proxy.example/callback"}
      })
      |> render_change(%{_target: ["provider", "redirect_uri"]})

      view
      |> form("#provider-form", %{
        "provider" => %{
          "name" => "Corp SSO",
          "issuer" => "https://corp.example",
          "client_id" => "corp-client",
          "client_secret" => @secret,
          "redirect_uri" => "https://proxy.example/callback"
        }
      })
      |> render_submit()

      [provider] = Oidc.list_providers()
      assert provider.redirect_uri == "https://proxy.example/callback"
    end

    test "a custom stored redirect URI is not overwritten", %{conn: conn} do
      provider = provider_fixture()
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/#{provider}/edit")

      view
      |> form("#provider-form", %{"provider" => %{"slug" => "acme-sso"}})
      |> render_submit()

      assert Oidc.get_provider!(provider.id).redirect_uri ==
               "https://claper.example/custom/callback"
    end
  end

  describe "slug" do
    test "follows the name of a new provider", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/new")

      view
      |> form("#provider-form", %{"provider" => %{"name" => "Corp SSO"}})
      |> render_change(%{_target: ["provider", "name"]})

      assert has_element?(view, "input[name='provider[slug]'][value='corp-sso']")

      assert has_element?(
               view,
               "input[name='provider[redirect_uri]'][value='#{UserOidcAuth.callback_url("corp-sso")}']"
             )
    end

    test "an edited slug no longer follows the name", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/new")

      view
      |> form("#provider-form", %{"provider" => %{"slug" => "corp"}})
      |> render_change(%{_target: ["provider", "slug"]})

      view
      |> form("#provider-form", %{"provider" => %{"name" => "Corp SSO", "slug" => "corp"}})
      |> render_change(%{_target: ["provider", "name"]})

      assert has_element?(view, "input[name='provider[slug]'][value='corp']")
    end

    test "a stored slug does not follow a renamed provider", %{conn: conn} do
      provider = provider_fixture()
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/#{provider}/edit")

      view
      |> form("#provider-form", %{"provider" => %{"name" => "Acme Workspace"}})
      |> render_submit()

      assert Oidc.get_provider!(provider.id).slug == "acme"
    end
  end

  describe "user attributes" do
    test "the three claim fields are stored as the provider mapping", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/new")

      view
      |> form("#provider-form", %{
        "provider" => %{
          "name" => "Corp SSO",
          "issuer" => "https://corp.example",
          "client_id" => "corp-client",
          "client_secret" => @secret,
          "claim_roles" => "groups",
          "claim_organization" => "org",
          "claim_photo_url" => "picture"
        }
      })
      |> render_submit()

      assert_redirect(view, ~p"/admin/oidc_providers")
      [provider] = Oidc.list_providers()

      assert provider.claim_mappings == %{
               "roles" => "groups",
               "organization" => "org",
               "photo_url" => "picture"
             }
    end

    test "the stored mapping is read back into the form", %{conn: conn} do
      provider = provider_fixture(%{claim_mappings: %{"roles" => "groups"}})
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/#{provider}/edit")

      assert has_element?(view, "input[name='provider[claim_roles]'][value='groups']")
      assert has_element?(view, "input[name='provider[claim_photo_url]'][value='']")
    end

    test "an edit keeps the untouched claims and drops a cleared one", %{conn: conn} do
      provider =
        provider_fixture(%{claim_mappings: %{"roles" => "groups", "photo_url" => "picture"}})

      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/#{provider}/edit")

      view
      |> form("#provider-form", %{"provider" => %{"claim_photo_url" => ""}})
      |> render_submit()

      assert_redirect(view, ~p"/admin/oidc_providers")
      assert Oidc.get_provider!(provider.id).claim_mappings == %{"roles" => "groups"}
    end

    test "a placeholder is never stored as a claim name", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/new")

      assert has_element?(view, "input[name='provider[claim_roles]'][placeholder='groups']")

      view
      |> form("#provider-form", %{
        "provider" => %{
          "name" => "Corp SSO",
          "issuer" => "https://corp.example",
          "client_id" => "corp-client",
          "client_secret" => @secret,
          "claim_roles" => ""
        }
      })
      |> render_submit()

      assert_redirect(view, ~p"/admin/oidc_providers")
      [provider] = Oidc.list_providers()
      assert provider.claim_mappings == %{}
    end
  end

  describe "trust and auto-redirect switches" do
    @trust_checked "#provider-form input[name='provider[trust_email_verified]'][checked]"
    @redirect_checked "#provider-form input[name='provider[auto_redirect_login]'][checked]"

    test "are labelled on the form", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/admin/oidc_providers/new")

      # The label of a checkbox field is followed by the text next to the box.
      assert field_label(html, "trust_email_verified") ==
               "Trust the email_verified claim" <> "Trust the email_verified claim"

      assert field_label(html, "auto_redirect_login") ==
               "Auto-redirect login" <> "Login page redirects to this provider"

      refute has_element?(view, @trust_checked)
      refute has_element?(view, @redirect_checked)
    end

    test "are stored and read back into the form", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/new")

      view
      |> form("#provider-form", %{
        "provider" => %{
          "name" => "Corp SSO",
          "issuer" => "https://corp.example",
          "client_id" => "corp-client",
          "client_secret" => @secret,
          "trust_email_verified" => "true",
          "auto_redirect_login" => "true"
        }
      })
      |> render_submit()

      assert_redirect(view, ~p"/admin/oidc_providers")
      [%{id: id}] = Oidc.list_providers()
      provider = Oidc.get_provider!(id)
      assert provider.trust_email_verified == true
      assert provider.auto_redirect_login == true

      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/#{provider}/edit")
      assert has_element?(view, @trust_checked)
      assert has_element?(view, @redirect_checked)
    end

    test "are switched off from the form", %{conn: conn} do
      provider = provider_fixture(%{trust_email_verified: true, auto_redirect_login: true})
      stored = Oidc.get_provider!(provider.id)
      assert stored.trust_email_verified == true
      assert stored.auto_redirect_login == true

      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/#{provider}/edit")

      view
      |> form("#provider-form", %{
        "provider" => %{"trust_email_verified" => "false", "auto_redirect_login" => "false"}
      })
      |> render_submit()

      assert_redirect(view, ~p"/admin/oidc_providers")
      updated = Oidc.get_provider!(provider.id)
      assert updated.trust_email_verified == false
      assert updated.auto_redirect_login == false
    end

    test "moving the redirect to a provider takes it away from the other", %{conn: conn} do
      first = provider_fixture(%{auto_redirect_login: true})
      second = provider_fixture(%{name: "Corp SSO", issuer: "https://corp.example"})
      assert Oidc.get_provider!(first.id).auto_redirect_login == true

      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/#{second}/edit")

      view
      |> form("#provider-form", %{"provider" => %{"auto_redirect_login" => "true"}})
      |> render_submit()

      assert_redirect(view, ~p"/admin/oidc_providers")
      assert Oidc.get_provider!(second.id).auto_redirect_login == true
      assert Oidc.get_provider!(first.id).auto_redirect_login == false
      assert Enum.count(Oidc.list_providers(), & &1.auto_redirect_login) == 1
    end

    test "the index names the provider holding the redirect", %{conn: conn} do
      marked = provider_fixture(%{auto_redirect_login: true})
      other = provider_fixture(%{name: "Corp SSO", issuer: "https://corp.example"})

      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers")

      assert has_element?(view, "#provider-#{marked.id} .badge", "Auto-redirect login")
      assert has_element?(view, "#provider-#{other.id}")
      refute has_element?(view, "#provider-#{other.id} .badge", "Auto-redirect login")
    end

    test "the details page shows both settings", %{conn: conn} do
      provider = provider_fixture(%{trust_email_verified: true, auto_redirect_login: false})

      {:ok, view, _html} = live(conn, ~p"/admin/oidc_providers/#{provider}")

      assert has_element?(view, "dl > div", ~r/Trust the email_verified claim\s+Yes/)
      assert has_element?(view, "dl > div", ~r/Auto-redirect login\s+No/)
    end
  end

  describe "form" do
    test "keeps OIDC technical labels and protocol options unchanged across locales", %{
      conn: conn
    } do
      {:ok, view, html} =
        conn
        |> put_req_header("accept-language", "de")
        |> live(~p"/admin/oidc_providers/new")

      {:ok, _english_view, english_html} =
        conn
        |> put_req_header("accept-language", "en")
        |> live(~p"/admin/oidc_providers/new")

      for {field, label} <- [
            {"issuer", "Issuer URL"},
            {"client_id", "Client ID"},
            {"client_secret", "Client Secret"},
            {"redirect_uri", "Redirect URI"},
            {"scope", "Scope"},
            {"response_type", "Response Type"},
            {"response_mode", "Response Mode"}
          ] do
        assert field_label(html, field) == label
        assert field_label(english_html, field) == label
      end

      refute field_label(html, "active") == field_label(english_html, "active")

      assert has_element?(
               view,
               "select[name='provider[response_type]'] option[value='code']",
               "Authorization Code"
             )

      assert has_element?(
               view,
               "select[name='provider[response_type]'] option[value='token']",
               "Implicit"
             )

      assert has_element?(
               view,
               "select[name='provider[response_type]'] option[value='code token']",
               "Hybrid"
             )

      assert has_element?(
               view,
               "select[name='provider[response_mode]'] option[value='query']",
               "Query"
             )

      assert has_element?(
               view,
               "select[name='provider[response_mode]'] option[value='fragment']",
               "Fragment"
             )

      assert has_element?(
               view,
               "select[name='provider[response_mode]'] option[value='form_post']",
               "Form Post"
             )
    end
  end

  defp field_label(html, field) do
    html
    |> Floki.parse_document!()
    |> Floki.find(".form-control")
    |> Enum.find(&(Floki.find(&1, "[name='provider[#{field}]']") != []))
    |> Floki.find("label > .label-text")
    |> Floki.text()
  end
end
