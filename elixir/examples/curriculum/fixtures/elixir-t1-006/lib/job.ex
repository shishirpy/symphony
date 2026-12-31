defmodule Job do
  @moduledoc "A job returned by a source adapter."

  @type t :: %__MODULE__{id: String.t()}
  defstruct [:id]
end
