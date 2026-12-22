defmodule SymphonyElixir.Curriculum.Task do
  @moduledoc """
  Validated, immutable curriculum task loaded from CSV.
  """

  @enforce_keys [:version, :id, :title, :instructions, :topic, :difficulty, :fixture, :verifier]
  defstruct [
    :version,
    :id,
    :title,
    :instructions,
    :topic,
    :difficulty,
    :fixture,
    :verifier,
    tags: [],
    prerequisites: [],
    max_attempts: 3,
    timeout_seconds: 900,
    enabled: true
  ]

  @type difficulty :: :beginner | :intermediate | :advanced
  @type t :: %__MODULE__{
          version: pos_integer(),
          id: String.t(),
          title: String.t(),
          instructions: String.t(),
          topic: String.t(),
          difficulty: difficulty(),
          fixture: Path.t(),
          verifier: String.t(),
          tags: [String.t()],
          prerequisites: [String.t()],
          max_attempts: pos_integer(),
          timeout_seconds: pos_integer(),
          enabled: boolean()
        }
end
