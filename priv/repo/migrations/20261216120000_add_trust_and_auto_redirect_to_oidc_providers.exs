defmodule Claper.Repo.Migrations.AddTrustAndAutoRedirectToOidcProviders do
  use Ecto.Migration

  def change do
    alter table(:oidc_providers) do
      add :trust_email_verified, :boolean, null: false, default: false
      add :auto_redirect_login, :boolean, null: false, default: false
    end

    # At most one provider may carry the login-page redirect.
    create index(:oidc_providers, [:auto_redirect_login],
             unique: true,
             where: "auto_redirect_login",
             name: :oidc_providers_auto_redirect_login_index
           )
  end
end
