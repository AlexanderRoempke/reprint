defmodule Reprint.Plan do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @derive {Jason.Encoder, only: [:id, :name, :revision, :spec, :inserted_at]}
  schema "plans" do
    field(:name, :string)
    field(:revision, :integer)
    field(:spec, :map)
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end

defmodule Reprint.Run do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @derive {Jason.Encoder, only: [:id, :plan_id, :status, :input, :output, :error, :inserted_at]}
  schema "runs" do
    field(:plan_id, :binary_id)
    field(:status, :string)
    field(:input, :map)
    field(:output, :map)
    field(:error, :string)
    timestamps(type: :utc_datetime_usec)
  end
end

defmodule Reprint.TrialPlan do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @derive {Jason.Encoder, only: [:id, :name, :revision, :spec, :inserted_at]}
  schema "trial_plans" do
    field(:name, :string)
    field(:revision, :integer)
    field(:spec, :map)
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end

defmodule Reprint.Device do
  use Ecto.Schema
  @primary_key {:id, :binary_id, autogenerate: true}
  @derive {Jason.Encoder, only: [:id, :name, :kind, :telemetry, :last_seen, :inserted_at]}
  schema "devices" do
    field(:name, :string)
    field(:kind, :string)
    field(:token_hash, :string)
    field(:telemetry, :map, default: %{})
    field(:last_seen, :utc_datetime_usec)
    timestamps(type: :utc_datetime_usec)
  end
end
