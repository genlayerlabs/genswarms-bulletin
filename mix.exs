defmodule GenswarmsBulletin.MixProject do
  use Mix.Project

  def project do
    [
      app: :genswarms_bulletin,
      version: "0.1.0",
      elixir: "~> 1.14",
      start_permanent: Mix.env() == :prod,
      source_url: "https://github.com/genlayerlabs/genswarms-bulletin",
      description:
        "Single-slot ambient operator note object for genswarms swarms — " <>
          "trusted-source-gated set/clear (fail closed), TTL expiry, " <>
          ":persistent_term read API hosts prepend to every agent turn",
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  # genswarms is a peer/runtime dependency provided by the host app (the object
  # callbacks are implemented by convention).
  defp deps do
    [
      {:jason, "~> 1.4"}
    ]
  end
end
