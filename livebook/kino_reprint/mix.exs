defmodule KinoReprint.MixProject do
  use Mix.Project

  def project,
    do: [
      app: :kino_reprint,
      version: "0.1.0",
      elixir: "~> 1.16",
      deps: [{:req, "~> 0.5"}]
    ]
end
