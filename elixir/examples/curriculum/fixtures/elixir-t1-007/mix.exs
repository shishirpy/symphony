defmodule JobReportExercise.MixProject do
  use Mix.Project

  def project do
    [
      app: :job_report_exercise,
      version: "0.1.0",
      elixir: "~> 1.15",
      deps: [
        {:credo, "~> 1.7", only: :dev, runtime: false},
        {:dialyxir, "~> 1.4", only: :dev, runtime: false}
      ]
    ]
  end
end
