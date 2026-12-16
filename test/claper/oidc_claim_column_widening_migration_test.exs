defmodule Claper.OidcClaimColumnWideningMigrationTest do
  use Claper.DataCase

  unless Code.ensure_loaded?(Claper.Repo.Migrations.WidenOidcIdentityClaimColumns) do
    Code.require_file(
      Path.expand(
        "../../priv/repo/migrations/20261216200000_widen_oidc_identity_claim_columns.exs",
        __DIR__
      )
    )
  end

  alias Claper.Repo.Migrations.WidenOidcIdentityClaimColumns, as: Migration

  setup do
    schema = "oidc_claim_column_widening_migration_#{System.unique_integer([:positive])}"
    Repo.query!("CREATE SCHEMA #{schema}")
    Repo.query!("SET LOCAL search_path TO #{schema}")

    Repo.query!("""
    CREATE TABLE oidc_users (
      id bigint PRIMARY KEY,
      roles varchar(255),
      organization varchar(255),
      photo_url varchar(255)
    )
    """)

    Repo.query!("""
    INSERT INTO oidc_users VALUES (1, 'admin,user', 'Acme', 'https://img.example/a.png')
    """)

    %{schema: schema}
  end

  test "the three claim columns become text and keep their values", %{schema: schema} do
    assert column_types(schema) == [
             ["organization", "character varying"],
             ["photo_url", "character varying"],
             ["roles", "character varying"]
           ]

    migrate_up()

    assert column_types(schema) == [
             ["organization", "text"],
             ["photo_url", "text"],
             ["roles", "text"]
           ]

    assert Repo.query!("SELECT * FROM oidc_users").rows == [
             [1, "admin,user", "Acme", "https://img.example/a.png"]
           ]

    long = String.duplicate("a", 299)
    Repo.query!("INSERT INTO oidc_users VALUES (2, $1, $1, $1)", [long])

    assert Repo.query!("SELECT * FROM oidc_users WHERE id = 2").rows == [[2, long, long, long]]
  end

  defp column_types(schema) do
    Repo.query!(
      """
      SELECT column_name::text, data_type::text FROM information_schema.columns
      WHERE table_schema = $1 AND table_name = 'oidc_users' AND column_name <> 'id'
      ORDER BY column_name
      """,
      [schema]
    ).rows
  end

  defp migrate_up do
    Ecto.Migration.Runner.run(
      Repo,
      Repo.config(),
      20_261_216_200_000,
      Migration,
      :forward,
      :up,
      :up,
      log: false
    )
  end
end
