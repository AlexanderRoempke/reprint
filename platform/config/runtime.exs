import Config

if config_env() == :test do
  config :reprint, start_services: false
  config :reprint, :admin_token, "test-admin-token"
  config :reprint, :worker_token, "test-worker-token"
else
  config :reprint, Reprint.Repo, log: false, url: System.fetch_env!("DATABASE_URL"), pool_size: 5
  config :reprint, :admin_token, System.fetch_env!("REPRINT_ADMIN_TOKEN")
  config :reprint, :worker_token, System.fetch_env!("REPRINT_WORKER_TOKEN")
end

config :reprint, :port, String.to_integer(System.get_env("PORT", "4000"))
