defmodule Reprint.Repo.Migrations.Foundation do
  use Ecto.Migration

  def change do
    create table(:plans) do
      add(:name, :text, null: false)
      add(:revision, :integer, null: false)
      add(:spec, :map, null: false)
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create(unique_index(:plans, [:name, :revision]))
    create(constraint(:plans, :positive_revision, check: "revision > 0"))

    create table(:runs) do
      add(:plan_id, references(:plans, type: :binary_id), null: false)
      add(:status, :text, null: false)
      add(:input, :map, null: false)
      add(:output, :map)
      add(:error, :text)
      timestamps(type: :utc_datetime_usec)
    end

    create(
      constraint(:runs, :valid_status,
        check: "status IN ('running','succeeded','failed','interrupted')"
      )
    )

    create table(:devices) do
      add(:name, :text, null: false)
      add(:kind, :text, null: false)
      add(:token_hash, :text, null: false)
      add(:telemetry, :map, null: false, default: %{})
      add(:last_seen, :utc_datetime_usec)
      timestamps(type: :utc_datetime_usec)
    end
  end
end
