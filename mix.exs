defmodule ReqLLMDatacircle.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/waynehamadi/req-llm-datacircle"

  def project do
    [
      app: :req_llm_datacircle,
      version: @version,
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      name: "ReqLLM Datacircle",
      description:
        "Four ReqLLM tools on Datacircle's open API: every GTM API, who is best for each, plan search, a provider.",
      homepage_url: "https://datacircle.dev",
      source_url: @source_url,
      package: [
        licenses: ["MIT"],
        links: %{"Datacircle" => "https://datacircle.dev", "GitHub" => @source_url}
      ]
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:req_llm, ">= 1.22.0 and < 2.0.0"},
      {:req, ">= 0.5.2"},
      {:jason, "~> 1.4"}
    ]
  end
end
