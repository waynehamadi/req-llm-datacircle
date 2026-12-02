defmodule ReqLLMDatacircle.Client do
  @moduledoc false
  # One GET of the API, asked compressed and unpacked (a provider's answer passes 1 MB), its JSON decoded. A 429 is
  # waited for once, as its Retry-After says.

  alias ReqLLMDatacircle.Error

  @base_url "https://api.datacircle.dev/v1"
  @agent "req-llm-datacircle/#{Mix.Project.config()[:version]}"

  # The longest a 429 is waited for, and the wait when its Retry-After says none.
  @longest_wait 60

  defstruct base_url: @base_url, receive_timeout: 30_000, req_options: []

  @type t :: %__MODULE__{base_url: String.t(), receive_timeout: pos_integer(), req_options: keyword()}

  def base_url, do: @base_url

  @spec new(keyword()) :: t()
  def new(opts) do
    %__MODULE__{
      base_url: opts |> Keyword.get(:base_url, @base_url) |> String.trim_trailing("/"),
      receive_timeout: Keyword.get(opts, :receive_timeout, 30_000),
      req_options: Keyword.get(opts, :req_options, [])
    }
  end

  @spec get(t(), String.t(), [{String.t(), String.t()}]) :: {:ok, term()} | {:error, Error.t()}
  def get(%__MODULE__{} = client, path, params \\ []) do
    request =
      Req.new(
        [
          url: client.base_url <> path,
          params: params,
          headers: [{"accept", "application/json"}, {"user-agent", @agent}],
          receive_timeout: client.receive_timeout,
          retry: false,
          # Req 0.6.1 and later ask no compression by themselves.
          compressed: true,
          decode_body: false
        ] ++ client.req_options
      )

    send_get(request, false)
  end

  defp send_get(request, waited) do
    case Req.request(request) do
      {:ok, %{status: 429} = response} when not waited ->
        Process.sleep(retry_after(response) * 1000)
        send_get(request, true)

      {:ok, %{status: status, body: body}} when status in 400..499 ->
        words =
          case Jason.decode(body) do
            {:ok, %{"error" => words}} when is_binary(words) and words != "" -> words
            _ -> "Datacircle's API answered #{status}"
          end

        {:error, Error.new(:api, words, status)}

      {:ok, %{status: 200, body: body}} ->
        case Jason.decode(body) do
          {:ok, answer} ->
            {:ok, answer}

          {:error, error} ->
            {:error, Error.new(:decode, "Datacircle's API answered no JSON: #{Exception.message(error)}")}
        end

      {:ok, %{status: status}} ->
        {:error, Error.new(:status, "Datacircle's API answered #{status}: try again later", status)}

      {:error, %{reason: :timeout}} ->
        {:error, Error.new(:timeout, "Datacircle's API did not answer in time: try again later")}

      {:error, exception} ->
        {:error, Error.new(:network, "Datacircle's API could not be reached: #{message(exception)}")}
    end
  end

  defp retry_after(response) do
    with [value | _] <- Req.Response.get_header(response, "retry-after"),
         {seconds, ""} when seconds in 1..@longest_wait <- Integer.parse(String.trim(value)) do
      seconds
    else
      _ -> @longest_wait
    end
  end

  defp message(exception) when is_exception(exception), do: Exception.message(exception)
  defp message(other), do: inspect(other)
end
