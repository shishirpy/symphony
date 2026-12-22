defmodule MyEnum do
  @moduledoc "Small recursive enumeration helpers."

  @spec map(list(input), (input -> output)) :: list(output) when input: term(), output: term()
  def map(_items, _mapper) do
    raise "not implemented"
  end
end
