defmodule Claper.Repo.Migrations.AddClaimMappingsToOidcProviders do
  use Ecto.Migration

  def change do
    alter table(:oidc_providers) do
      add :claim_mappings, :map, null: false, default: %{}
    end
  end
end
