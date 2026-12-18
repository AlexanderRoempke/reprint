defmodule Reprint.MixProject do
  use Mix.Project
  def project, do: [app: :reprint, version: "0.1.0", elixir: "~> 1.19", deps: deps()]
  def application, do: [extra_applications: [:logger, :crypto], mod: {Reprint.Application, []}]

  defp deps,
    do: [
      {:bandit, "~> 1.8"},
      {:plug, "~> 1.18"},
      {:jason, "~> 1.4"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, "~> 0.21"},
      {:req, "~> 0.5"}
    ]
end
