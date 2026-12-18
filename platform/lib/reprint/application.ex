defmodule Reprint.Application do
  use Application

  def start(_type, _args) do
    children =
      if Application.get_env(:reprint, :start_services, true) do
        [
          Reprint.Repo,
          Reprint.Boot,
          {Bandit,
           plug: Reprint.Router, scheme: :http, port: Application.fetch_env!(:reprint, :port)}
        ]
      else
        []
      end

    Supervisor.start_link(children, strategy: :one_for_one, name: Reprint.Supervisor)
  end
end

defmodule Reprint.Boot do
  use GenServer
  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

  def init(_) do
    Ecto.Migrator.run(Reprint.Repo, Application.app_dir(:reprint, "priv/repo/migrations"), :up,
      all: true
    )

    import Ecto.Query

    Reprint.Repo.update_all(from(r in Reprint.Run, where: r.status == "running"),
      set: [status: "interrupted", error: "Platform restarted; no automatic replay"]
    )

    {:ok, nil}
  end
end

defmodule Reprint.Repo do
  use Ecto.Repo, otp_app: :reprint, adapter: Ecto.Adapters.Postgres
end
