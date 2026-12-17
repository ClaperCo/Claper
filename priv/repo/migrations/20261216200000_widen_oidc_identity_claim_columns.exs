defmodule Claper.Repo.Migrations.WidenOidcIdentityClaimColumns do
  use Ecto.Migration

  # These three columns store a mapped claim as the provider asserted it. A claim sent
  # as a list is comma-joined, so its length has no useful bound.
  def up do
    alter table(:oidc_users) do
      modify :roles, :text
      modify :organization, :text
      modify :photo_url, :text
    end
  end

  # This fails if a stored claim is longer than 255 characters: Postgres refuses the
  # conversion (SQLSTATE 22001) rather than truncating the value. Shorten or clear
  # those rows before rolling back.
  def down do
    alter table(:oidc_users) do
      modify :roles, :string
      modify :organization, :string
      modify :photo_url, :string
    end
  end
end
