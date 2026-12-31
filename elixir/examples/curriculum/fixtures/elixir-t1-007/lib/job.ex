defmodule Job do
  @moduledoc "A job with an owner and execution status."

  @type t :: %__MODULE__{owner: String.t(), status: :queued | :running | :completed | :failed}
  defstruct [:owner, status: :queued]
end
