import Config

config :slink, token_signing_secret: "KVKw46+5NVs26nGrZg5DBXfTm5Uq4iyf"
# `mix dev.admin` reads this through `Slink.Admins.master_email/0`.
config :slink, master_email: "admin@l.h"
config :bcrypt_elixir, log_rounds: 1

config :ash,
  policies: [show_policy_breakdowns?: true],
  keyset_signing_secret: "5xfLRejCscoMVyxIvfBO8el0H6v8QDF70DSjs8UJSJ4",
  disable_async?: true

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :slink, Slink.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "slink_test2#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :slink, SlinkWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "m0L3768UuHcvNxelbJ7piYOLiv9LMD3NVv3wi9f6ug75AztdTf5ox3oOLnGX2ebj",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
