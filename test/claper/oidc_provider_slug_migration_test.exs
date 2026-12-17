defmodule Claper.OidcProviderSlugMigrationTest do
  use Claper.DataCase

  unless Code.ensure_loaded?(Claper.Repo.Migrations.AddSlugToOidcProviders) do
    Code.require_file(
      Path.expand(
        "../../priv/repo/migrations/20261008141844_add_slug_to_oidc_providers.exs",
        __DIR__
      )
    )
  end

  alias Claper.Repo.Migrations.AddSlugToOidcProviders, as: Migration

  # The format Provider.changeset/2 enforces.
  @slug_format ~r/^[a-z0-9]+(-[a-z0-9]+)*$/

  setup do
    schema = "oidc_provider_slug_migration_#{System.unique_integer([:positive])}"
    Repo.query!("CREATE SCHEMA #{schema}")
    Repo.query!("SET LOCAL search_path TO #{schema}")
    Repo.query!("CREATE TABLE oidc_providers (id bigint PRIMARY KEY, name varchar(255))")

    :ok
  end

  test "a name that collides with a slug the backfill just produced still gets a unique one" do
    insert_providers([[1, "X"], [2, "X"], [3, "X 2"]])

    # Before the fix this fails on the unique index: Key (slug)=(x-2) is duplicated.
    migrate_up()

    assert [[1, "x"], [2, second], [3, third]] = slugs()
    assert_valid_slugs(["x", second, third])

    # Last: the refused insert leaves nothing to query afterwards.
    error =
      assert_raise Postgrex.Error, fn ->
        Repo.query!("INSERT INTO oidc_providers (id, name) VALUES (99, 'Later')")
      end

    assert error.postgres.code == :not_null_violation
  end

  test "a name that yields no usable slug falls back to a generic one" do
    insert_providers([[1, "日本"], [2, "Confirm"], [3, "Corp SSO"]])

    migrate_up()

    assert [[1, first], [2, second], [3, "corp-sso"]] = slugs()
    assert_valid_slugs([first, second, "corp-sso"])
    assert first =~ ~r/^provider/
    assert second =~ ~r/^provider/
  end

  test "a stored slug is kept and is not given to another row" do
    Repo.query!("ALTER TABLE oidc_providers ADD COLUMN slug varchar(255)")

    # The row without a slug comes first, so only reading the stored slugs up front avoids it.
    insert_providers([[1, "Kept"], [2, "Anything"]])
    Repo.query!("UPDATE oidc_providers SET slug = 'kept' WHERE id = 2")

    migrate_up()

    assert [[1, derived], [2, "kept"]] = slugs()
    assert_valid_slugs([derived, "kept"])
  end

  test "the suffix of a duplicate does not push the slug over the column limit" do
    name = String.duplicate("a", 255)
    insert_providers([[1, name], [2, name]])

    migrate_up()

    assert [[1, ^name], [2, second]] = slugs()
    assert_valid_slugs([name, second])
    assert String.length(second) <= 255
  end

  defp insert_providers(rows) do
    for row <- rows do
      Repo.query!("INSERT INTO oidc_providers (id, name) VALUES ($1, $2)", row)
    end
  end

  defp slugs, do: Repo.query!("SELECT id, slug FROM oidc_providers ORDER BY id").rows

  defp assert_valid_slugs(slugs) do
    assert Enum.uniq(slugs) == slugs

    for slug <- slugs do
      assert slug =~ @slug_format
      refute slug == "confirm"
    end
  end

  defp migrate_up do
    Ecto.Migration.Runner.run(
      Repo,
      Repo.config(),
      20_261_008_141_844,
      Migration,
      :forward,
      :up,
      :up,
      log: false
    )
  end
end
