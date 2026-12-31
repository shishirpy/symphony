defmodule Job do
  @moduledoc "A job with a validated identifier and priority."

  @type priority :: :low | :normal | :high
  @type t :: %__MODULE__{id: String.t(), priority: priority()}
  defstruct [:id, priority: :normal]

  @spec new(map()) :: {:ok, t()} | {:error, :invalid_id | :invalid_priority}
  def new(_attrs), do: {:error, :invalid_id}
end
