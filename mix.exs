defmodule DncWatchdog.MixProject do
  use Mix.Project

  def project do
    [
      app: :dnc_watchdog,
      version: "0.1.0",
      elixir: "~> 1.14",
      elixirc_paths: elixirc_paths(Mix.env()),
      elixirc_options: [warnings_as_errors: true],
      start_permanent: Mix.env() == :prod,
      compilers: [:boundary] ++ Mix.compilers(),
      boundary: [
        default: [
          check: [
            apps: [
              :phoenix,
              :phoenix_live_view,
              :phoenix_html,
              :phoenix_ecto,
              :ecto,
              :ecto_sql,
              :exqlite,
              :finch,
              :chromic_pdf,
              {:mix, :runtime}
            ]
          ]
        ]
      ],
      aliases: aliases(),
      deps: deps(),
      dialyzer: [
        plt_file: {:no_warn, "priv/plts/dnc_watchdog.plt"},
        plt_core_path: "priv/plts",
        plt_add_apps: [:ex_unit, :mix],
        ignore_warnings: ".dialyzer_ignore.exs",
        list_unused_filters: true
      ]
    ]
  end

  def cli do
    [
      preferred_envs: [
        "quality.check": :test,
        "quality.dialyzer": :test,
        credo: :test,
        dialyzer: :test,
        sobelow: :test,
        "deps.audit": :test,
        test: :test
      ]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {DncWatchdog.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:phoenix, "~> 1.7.21"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.10"},
      {:ecto_sqlite3, "~> 0.18"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2"},
      {:floki, ">= 0.30.0", only: :test},
      {:lazy_html, "~> 0.1.13", only: :test},
      {:phoenix_live_dashboard, "~> 0.8.3"},
      {:esbuild, "~> 0.8", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.2.0", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.1.1",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      {:swoosh, "~> 1.28"},
      {:finch, "~> 0.24"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 0.26"},
      {:jason, "~> 1.2"},
      {:dns_cluster, "~> 0.1.1"},
      {:bandit, "~> 1.12"},
      {:exqlite, "~> 0.27"},
      {:chromic_pdf, "~> 1.17"},
      {:boundary, "~> 0.10", runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.16.0", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      # Boundary and test files do not use the Elixir compiler's project options.
      "compile.boundary": ["compile.boundary --warnings-as-errors"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test --warnings-as-errors"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["tailwind dnc_watchdog", "esbuild dnc_watchdog"],
      "assets.deploy": [
        "tailwind dnc_watchdog --minify",
        "esbuild dnc_watchdog --minify",
        "phx.digest"
      ],
      "quality.check": [
        "compile --warnings-as-errors",
        "format --check-formatted",
        "credo --min-priority high",
        "sobelow",
        "deps.audit",
        "test"
      ],
      # Separate from quality.check: the first run builds a PLT (slow).
      "quality.dialyzer": ["dialyzer --format short"]
    ]
  end
end
