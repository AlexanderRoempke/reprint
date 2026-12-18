defmodule Reprint.Repo.Migrations.TrialPlans do
  use Ecto.Migration

  def change do
    create table(:trial_plans, primary_key: false) do
      add(:id, :binary_id, primary_key: true)
      add(:name, :string, null: false)
      add(:revision, :integer, null: false)
      add(:spec, :map, null: false)
      add(:inserted_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:trial_plans, [:name, :revision]))
  end
end
