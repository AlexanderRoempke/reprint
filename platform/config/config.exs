import Config
config :reprint, ecto_repos: [Reprint.Repo]
config :reprint, Reprint.Repo, migration_primary_key: [name: :id, type: :binary_id]
