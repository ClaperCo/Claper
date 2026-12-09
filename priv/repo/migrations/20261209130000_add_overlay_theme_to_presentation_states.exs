defmodule Claper.Repo.Migrations.AddOverlayThemeToPresentationStates do
  use Ecto.Migration

  def change do
    alter table(:presentation_states) do
      add :overlay_theme, :string, default: "dark", null: false
    end
  end
end
