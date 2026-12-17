defmodule Claper.Repo.Migrations.AddSlugToOidcProviders do
  use Ecto.Migration

  def up do
    # A slug that is already stored is kept, so the columns may exist beforehand.
    alter table(:oidc_providers) do
      add_if_not_exists :slug, :string
      add_if_not_exists :position, :integer, default: 0
      add_if_not_exists :logo_url, :string
    end

    # The backfill below queries the new column, so the queued ALTER TABLE has to run first.
    flush()

    # Backfill a URL-safe identifier from the display name. The login routes
    # address a provider by slug, so it has to exist for rows created before
    # this migration.
    backfill_slugs()

    execute("ALTER TABLE oidc_providers ALTER COLUMN slug SET NOT NULL")

    # The (issuer, sub) uniqueness of oidc_users is owned by
    # 20261026150000_scope_oidc_subjects_to_issuers, which keeps the oldest
    # binding of duplicates.
    create unique_index(:oidc_providers, [:slug])
  end

  def down do
    drop unique_index(:oidc_providers, [:slug])

    alter table(:oidc_providers) do
      remove :logo_url
      remove :position
      remove :slug
    end
  end

  # Loops until the slug is unique: a name can collide both with a stored slug and
  # with a slug this same backfill just produced ("X", "X", "X 2" -> "x", "x-2", "x-2").
  defp backfill_slugs do
    rows = repo().query!("SELECT id, slug, name FROM oidc_providers ORDER BY id").rows
    taken = for [_id, slug, _name] <- rows, slug != nil, into: MapSet.new(), do: slug

    Enum.reduce(rows, taken, fn
      [id, nil, name], taken ->
        slug = unique_slug(base_slug(name), id, taken)
        repo().query!("UPDATE oidc_providers SET slug = $1 WHERE id = $2", [slug, id])
        MapSet.put(taken, slug)

      [_id, _slug, _name], taken ->
        taken
    end)
  end

  # Filter first, then lowercase: String.downcase/1 can grow a string ("İ" becomes
  # "i" plus a combining dot) and the slug column is varchar(255), while Postgres lower()
  # does not. Filtering first keeps the result no longer than the name.
  defp base_slug(name) do
    base =
      name
      |> String.replace(~r/[^a-zA-Z0-9]+/u, "-")
      |> String.downcase()
      |> String.trim("-")

    # Nothing is left of a name without any ASCII letter or digit, and "confirm" is
    # unreachable: /users/auth/confirm is a literal route above /users/auth/:provider.
    if base in ["", "confirm"], do: "provider", else: base
  end

  # The base, then base-id, base-id-2, base-id-3... The taken set is finite, so one is free.
  defp unique_slug(base, id, taken) do
    if base in taken, do: suffixed_slug(base, id, taken, 1), else: base
  end

  defp suffixed_slug(base, id, taken, attempt) do
    suffix = if attempt == 1, do: "-#{id}", else: "-#{id}-#{attempt}"

    # The suffix must not push a long base over the varchar(255) column.
    kept = base |> String.slice(0, 255 - String.length(suffix)) |> String.trim_trailing("-")
    slug = kept <> suffix

    if slug in taken, do: suffixed_slug(base, id, taken, attempt + 1), else: slug
  end
end
