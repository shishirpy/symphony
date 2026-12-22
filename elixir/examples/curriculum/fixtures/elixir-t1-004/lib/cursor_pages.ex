defmodule CursorPages do
  @moduledoc "Builds a lazy stream from cursor-based pages."

  @type cursor :: term()
  @spec stream((cursor() | nil -> {list(term()), cursor() | nil})) :: Enumerable.t()
  def stream(_fetch_page) do
    raise "not implemented"
  end
end
