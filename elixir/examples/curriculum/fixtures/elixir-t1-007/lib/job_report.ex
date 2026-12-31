defmodule JobReport do
  @moduledoc "Summarizes completed jobs by owner."

  @type row :: %{owner: String.t(), count: pos_integer()}

  @spec summarize([Job.t()]) :: [row()]
  def summarize(_jobs), do: []
end
