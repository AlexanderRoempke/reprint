defmodule Reprint.Platform do
  import Ecto.Query
  alias Reprint.{Repo, Plan, Run, Device, TrialPlan}
  @modules ["python.mean", "rust.mean"]
  def modules, do: @modules

  def registry,
    do: Application.app_dir(:reprint, "priv/modules.json") |> File.read!() |> Jason.decode!()

  def plans, do: Repo.all(from(p in Plan, order_by: [desc: p.inserted_at]))
  def runs, do: Repo.all(from(r in Run, order_by: [desc: r.inserted_at], limit: 100))
  def devices, do: Repo.all(from(d in Device, order_by: d.name))

  def valid_values?(values),
    do:
      is_list(values) and length(values) in 1..1000 and
        Enum.all?(values, &(is_number(&1) and abs(&1) <= 1.0e100))

  def create_plan(%{"name" => name, "module" => module, "values" => values})
      when is_binary(name) do
    if String.length(String.trim(name)) in 1..120 and module in @modules and valid_values?(values) do
      revision =
        (Repo.one(from(p in Plan, where: p.name == ^name, select: max(p.revision))) || 0) + 1

      %Plan{}
      |> Ecto.Changeset.change(
        name: name,
        revision: revision,
        spec: %{
          "module" => module,
          "values" => values,
          "module_revision" => registry()[module]["source_sha256"]
        }
      )
      |> Ecto.Changeset.unique_constraint([:name, :revision])
      |> Repo.insert()
    else
      {:error, :invalid_plan}
    end
  end

  def create_plan(_), do: {:error, :invalid_plan}

  def get(schema, id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> Repo.get(schema, uuid)
      :error -> nil
    end
  end

  def run_plan(id) do
    case get(Plan, id) do
      nil ->
        {:error, :not_found}

      plan ->
        run = Repo.insert!(%Run{plan_id: plan.id, status: "running", input: plan.spec})

        attrs =
          case invoke_plan(plan.spec) do
            {:ok, output} -> [status: "succeeded", output: output]
            {:error, reason} -> [status: "failed", error: reason]
          end

        {:ok, run |> Ecto.Changeset.change(attrs) |> Repo.update!()}
    end
  end

  defp invoke_plan(spec) do
    current = registry()[spec["module"]]["source_sha256"]

    if spec["module_revision"] == current do
      invoke(spec["module"], %{"values" => spec["values"]})
    else
      {:error, "Module version changed; create a new plan revision"}
    end
  end

  def invoke(module, %{"values" => values} = input) when module in @modules do
    if valid_values?(values) do
      base =
        case module do
          "python.mean" -> System.get_env("PYTHON_WORKER_URL", "http://python-worker:8080")
          "rust.mean" -> System.get_env("RUST_WORKER_URL", "http://rust-worker:8080")
        end

      case Req.post(base <> "/execute",
             json: %{"version" => 1, "input" => input},
             headers: [
               {"authorization", "Bearer " <> Application.fetch_env!(:reprint, :worker_token)}
             ],
             retry: false,
             receive_timeout: 8_000,
             connect_options: [timeout: 2_000]
           ) do
        {:ok,
         %{
           status: 200,
           body: %{"version" => 1, "output" => %{"mean" => mean, "count" => count} = output}
         }}
        when is_number(mean) and is_integer(count) and count > 0 ->
          {:ok, output}

        {:ok, %{status: status}} ->
          {:error, "Worker response rejected (HTTP #{status})"}

        {:error, _} ->
          {:error, "Worker unavailable or timed out"}
      end
    else
      {:error, "Invalid values"}
    end
  end

  def invoke(_, _), do: {:error, "Unknown module or invalid input"}

  def rust_run(%{"source" => source}) when is_binary(source) do
    if byte_size(source) in 1..65_536 do
      base = System.get_env("RUST_WORKER_URL", "http://rust-worker:8080")

      case Req.post(base <> "/rust",
             json: %{"version" => 1, "input" => %{"source" => source}},
             headers: [
               {"authorization", "Bearer " <> Application.fetch_env!(:reprint, :worker_token)}
             ],
             retry: false,
             receive_timeout: 45_000,
             connect_options: [timeout: 2_000]
           ) do
        {:ok, %{status: 200, body: %{"version" => 1, "output" => %{"status" => status} = output}}}
        when status in ["ok", "compile_error", "runtime_error"] ->
          {:ok, output}

        {:ok, %{status: status}} ->
          {:error, "Worker response rejected (HTTP #{status})"}

        {:error, _} ->
          {:error, "Worker unavailable or timed out"}
      end
    else
      {:error, "Invalid source"}
    end
  end

  def rust_run(_), do: {:error, "Invalid source"}

  def trial_plans, do: Repo.all(from(t in TrialPlan, order_by: [desc: t.inserted_at], limit: 50))

  def trial_design(factors, replicates, randomize, seed)
      when is_list(factors) and length(factors) in 1..6 and is_integer(replicates) and
             replicates in 1..5 and is_boolean(randomize) and is_integer(seed) do
    valid_factor? = fn
      %{"name" => n, "levels" => levels} = f ->
        is_binary(n) and String.length(String.trim(n)) in 1..60 and is_list(levels) and
          length(levels) in 1..6 and
          Enum.all?(levels, fn l ->
            (is_number(l) and abs(l) <= 1.0e100) or
              (is_binary(l) and String.length(String.trim(l)) in 1..40)
          end) and
          (Map.get(f, "unit", "") == "" or
             (is_binary(f["unit"]) and String.length(String.trim(f["unit"])) in 1..20))

      _ ->
        false
    end

    if Enum.all?(factors, valid_factor?) do
      combos =
        Enum.reduce(factors, [[]], fn f, acc ->
          for row <- acc, level <- f["levels"], do: row ++ [{f["name"], level}]
        end)

      if length(combos) * replicates <= 500 do
        runs =
          combos
          |> List.duplicate(replicates)
          |> Enum.flat_map(& &1)
          |> then(fn rows ->
            if randomize do
              :rand.seed(:exsss, seed)
              Enum.shuffle(rows)
            else
              rows
            end
          end)
          |> Enum.with_index(1)
          |> Enum.map(fn {row, i} -> %{"run" => i, "values" => Map.new(row)} end)

        {:ok, runs}
      else
        {:error, "Zu viele Läufe (max. 500): Stufen oder Wiederholungen reduzieren"}
      end
    else
      {:error,
       "Jeder Prozessparameter braucht einen Namen und 1–6 Werte (Zahlen oder Text); Einheit optional (max. 20 Zeichen)"}
    end
  end

  def trial_design(_, _, _, _), do: {:error, "Ungültige Design-Parameter"}

  def create_trial_plan(%{"name" => name, "goal" => goal} = input)
      when is_binary(name) and is_binary(goal) do
    if String.length(String.trim(name)) in 1..120 and String.length(goal) <= 200 do
      factors = input["factors"] || []
      replicates = input["replicates"] || 1
      randomize = input["randomize"] || false
      seed = input["seed"] || 1

      case trial_design(factors, replicates, randomize, seed) do
        {:ok, runs} ->
          revision =
            (Repo.one(from(t in TrialPlan, where: t.name == ^name, select: max(t.revision))) || 0) +
              1

          %TrialPlan{}
          |> Ecto.Changeset.change(
            name: name,
            revision: revision,
            spec: %{
              "goal" => goal,
              "factors" => factors,
              "design" => "full_factorial",
              "replicates" => replicates,
              "randomize" => randomize,
              "seed" => seed,
              "runs" => runs
            }
          )
          |> Ecto.Changeset.unique_constraint([:name, :revision])
          |> Repo.insert()

        {:error, reason} ->
          {:error, reason}
      end
    else
      {:error, :invalid_trial_plan}
    end
  end

  def create_trial_plan(_), do: {:error, :invalid_trial_plan}

  def register_device(%{"name" => name, "kind" => kind})
      when is_binary(name) and kind in ["simulator", "raspberry-pi", "ipc"] do
    if String.length(String.trim(name)) in 1..120 do
      token = :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)
      {:ok, device} = Repo.insert(%Device{name: name, kind: kind, token_hash: hash(token)})
      {:ok, %{device: device, token: token}}
    else
      {:error, :invalid_device}
    end
  end

  def register_device(_), do: {:error, :invalid_device}

  def heartbeat(id, token, telemetry)
      when is_map(telemetry) and not is_map_key(telemetry, "_json") do
    case get(Device, id) do
      %Device{} = device ->
        if Plug.Crypto.secure_compare(device.token_hash, hash(token)) do
          device
          |> Ecto.Changeset.change(telemetry: telemetry, last_seen: DateTime.utc_now())
          |> Repo.update()
        else
          {:error, :unauthorized}
        end

      nil ->
        {:error, :unauthorized}
    end
  end

  def heartbeat(_, _, _), do: {:error, :invalid_telemetry}
  defp hash(token), do: :crypto.hash(:sha256, token) |> Base.encode16(case: :lower)
end
