defmodule Reprint.Router do
  use Plug.Router
  plug(:match)
  plug(:authenticate)
  plug(Plug.Parsers, parsers: [:json], json_decoder: Jason, length: 65_536)
  plug(:dispatch)

  defp token(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> value] -> value
      _ -> ""
    end
  end

  defp authenticate(conn, _) do
    public = conn.method == "GET" and conn.request_path == "/health"

    device_route =
      conn.method == "POST" and match?(["api", "devices", _, "heartbeat"], conn.path_info)

    if public or device_route or
         Plug.Crypto.secure_compare(token(conn), Application.fetch_env!(:reprint, :admin_token)) do
      conn
    else
      conn |> json(401, %{error: "Unauthorized"}) |> halt()
    end
  end

  defp json(conn, status, body),
    do:
      conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(body))

  defp result(conn, {:ok, value}, status), do: json(conn, status, value)
  defp result(conn, {:error, :not_found}, _), do: json(conn, 404, %{error: "Not found"})
  defp result(conn, {:error, :unauthorized}, _), do: json(conn, 401, %{error: "Unauthorized"})

  defp result(conn, {:error, reason}, _) when is_binary(reason),
    do: json(conn, 422, %{error: reason})

  defp result(conn, {:error, _}, _),
    do: json(conn, 422, %{error: "Invalid request or revision conflict"})

  get "/health" do
    case Ecto.Adapters.SQL.query(Reprint.Repo, "SELECT 1", []) do
      {:ok, _} -> json(conn, 200, %{status: "ok", database: "ok"})
      _ -> json(conn, 503, %{status: "unavailable"})
    end
  end

  get("/api/modules", do: json(conn, 200, %{modules: Reprint.Platform.modules()}))
  get("/api/plans", do: json(conn, 200, %{plans: Reprint.Platform.plans()}))
  post("/api/plans", do: result(conn, Reprint.Platform.create_plan(conn.body_params), 201))
  get("/api/runs", do: json(conn, 200, %{runs: Reprint.Platform.runs()}))
  post("/api/plans/:id/run", do: result(conn, Reprint.Platform.run_plan(id), 201))

  post("/api/modules/:id/execute",
    do: result(conn, Reprint.Platform.invoke(id, conn.body_params), 200)
  )

  post("/api/rust/run", do: result(conn, Reprint.Platform.rust_run(conn.body_params), 200))

  get("/api/trial-plans", do: json(conn, 200, %{trial_plans: Reprint.Platform.trial_plans()}))

  post("/api/trial-plans",
    do: result(conn, Reprint.Platform.create_trial_plan(conn.body_params), 201)
  )

  post("/api/trial-plans/preview",
    do:
      result(
        conn,
        Reprint.Platform.trial_design(
          conn.body_params["factors"] || [],
          conn.body_params["replicates"] || 1,
          conn.body_params["randomize"] || false,
          conn.body_params["seed"] || 1
        ),
        200
      )
  )

  get("/api/devices", do: json(conn, 200, %{devices: Reprint.Platform.devices()}))
  post("/api/devices", do: result(conn, Reprint.Platform.register_device(conn.body_params), 201))

  post("/api/devices/:id/heartbeat",
    do: result(conn, Reprint.Platform.heartbeat(id, token(conn), conn.body_params), 200)
  )

  match(_, do: json(conn, 404, %{error: "Not found"}))
end
