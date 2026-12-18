defmodule KinoReprint do
  @moduledoc "Livebook access to the Reprint platform: devices, plans, runs."

  def devices, do: get("/api/devices")["devices"]
  def plans, do: get("/api/plans")["plans"]
  def runs, do: get("/api/runs")["runs"]

  def trial_plans, do: get("/api/trial-plans")["trial_plans"]

  def preview_trial_plan(draft) do
    case post("/api/trial-plans/preview", draft) do
      {:ok, runs} -> {:ok, runs}
      {:error, message} -> {:error, message}
    end
  end

  def create_trial_plan(draft) do
    case post("/api/trial-plans", draft, 30_000) do
      {:ok, body} -> body
      {:error, message} -> raise(message)
    end
  end

  def register_device(name, kind) do
    case post("/api/devices", %{name: name, kind: kind}) do
      {:ok, body} -> body
      {:error, message} -> raise(message)
    end
  end

  def create_plan(name, module, values) do
    case post("/api/plans", %{name: name, module: module, values: values}) do
      {:ok, body} -> body
      {:error, message} -> raise(message)
    end
  end

  def run_plan(id) do
    case post("/api/plans/" <> id <> "/run", %{}) do
      {:ok, body} -> body
      {:error, message} -> raise(message)
    end
  end

  defp token,
    do:
      System.get_env("LB_REPRINT_TOKEN") || System.get_env("REPRINT_ADMIN_TOKEN") ||
        raise(
          "No platform token: set REPRINT_ADMIN_TOKEN in the server environment or the REPRINT_TOKEN Livebook secret"
        )

  defp url, do: System.get_env("REPRINT_SERVER_URL", "http://platform:4000")

  defp headers, do: [{"authorization", "Bearer " <> token()}]

  defp post(path, body, timeout \\ 15_000) do
    response =
      Req.post!(url() <> path,
        headers: headers(),
        json: body,
        retry: false,
        receive_timeout: timeout
      )

    if response.status in [200, 201],
      do: {:ok, response.body},
      else:
        {:error, (is_map(response.body) && response.body["error"]) || "HTTP #{response.status}"}
  end

  defp get(path) do
    response = Req.get!(url() <> path, headers: headers(), retry: false, receive_timeout: 15_000)

    if response.status == 200,
      do: response.body,
      else: raise("HTTP #{response.status}: #{inspect(response.body)}")
  end
end
