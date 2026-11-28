defmodule ReqLLMDatacircle.Error do
  @moduledoc """
  A call that gave no data. Its message is what the model reads: the API's own words, or what to send instead, so
  that it can call again. A tool call gives it as `{:error, error}`, and `ReqLLM.Context.execute_and_append_tools/3` gives
  it to the model as `{"error": "..."}`.

  `reason` is one of:

  * `:advice` - arguments no call can take, like an empty slug: what to send instead
  * `:api` - a 4xx answer, with the API's words and what to send instead where the tool knows it
  * `:status` - another answer than 200 or a 4xx
  * `:timeout` - no answer in time
  * `:network` - the API could not be reached
  * `:decode` - an answer that is no JSON of the API's
  """

  defexception [:reason, :status, :message]

  @type reason :: :advice | :api | :status | :timeout | :network | :decode
  @type t :: %__MODULE__{reason: reason(), status: non_neg_integer() | nil, message: String.t()}

  @doc false
  def new(reason, message, status \\ nil), do: %__MODULE__{reason: reason, status: status, message: message}

  @doc """
  Whether the same call may work later: a 429, a 5xx, no answer in time or no answer.
  """
  @spec retryable?(t()) :: boolean()
  def retryable?(%__MODULE__{reason: :api, status: status}), do: status == 429
  def retryable?(%__MODULE__{reason: :status, status: status}), do: status >= 500
  def retryable?(%__MODULE__{reason: reason}), do: reason in [:timeout, :network]
end

defimpl String.Chars, for: ReqLLMDatacircle.Error do
  # Its message, for code that gives a tool's error to the model with to_string/1, as req_llm did before 1.18.
  def to_string(error), do: error.message
end
