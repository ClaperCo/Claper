defmodule Claper.Repo.Migrations.AddModerationToPosts do
  use Ecto.Migration

  def up do
    alter table(:posts) do
      add :approved, :boolean, default: true, null: false
      add :deleted_at, :naive_datetime, null: true
    end

    create index(:posts, [:deleted_at])
    create index(:posts, [:event_id, :approved])

    alter table(:presentation_states) do
      add :moderation_enabled, :boolean, default: false, null: false
    end
  end

  def down do
    alter table(:presentation_states) do
      remove :moderation_enabled
    end

    drop index(:posts, [:event_id, :approved])
    drop index(:posts, [:deleted_at])

    alter table(:posts) do
      remove :deleted_at
      remove :approved
    end
  end
end
