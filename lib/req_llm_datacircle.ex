defmodule ReqLLMDatacircle do
  @moduledoc """
  Four `ReqLLM.Tool`s on Datacircle's open API, https://api.datacircle.dev/v1: every GTM API, who is best for each,
  plan search and a provider. No key and no account.

      tools = ReqLLMDatacircle.tools()
      {:ok, response} = ReqLLM.generate_text(model, context, tools: tools)

  Each tool answers `{:ok, json}` with the API's data, or `{:error, %ReqLLMDatacircle.Error{}}` whose message is the
  API's own words and what to send instead: `ReqLLM.Context.execute_and_append_tools/3` gives it to the model as
  `{"error": "..."}`, so that the model can call again.

  ## Options

  `tools/1`, `tool/2` and the calls below take:

  * `:receive_timeout` - how long a call waits for the API, in ms. 30,000 when left out.
  * `:req_options` - options of your own for `Req.new/1`, like `:connect_options` for a proxy.
  * `:base_url` - the API's address. https://api.datacircle.dev/v1 when left out.
  """

  alias ReqLLMDatacircle.{Client, Error, Logic}

  @list_apis "datacircle_list_apis"
  @best_plans "datacircle_best_plans"
  @search_plans "datacircle_search_plans"
  @provider "datacircle_provider"
  @names [@list_apis, @best_plans, @search_plans, @provider]

  @about %{
    @list_apis =>
      "Lists the GTM APIs on Datacircle's sheet (https://datacircle.dev), with each API's slug, how many plans and providers it has and its best plan. Call it for an API's slug you don't know: datacircle_best_plans takes a slug, like email-finder. A provider's plans are in datacircle_search_plans and datacircle_provider.",
    @best_plans =>
      "Gives an API's plans best first by their score out of 100 on Datacircle's benchmark (https://datacircle.dev), each with its rank, provider, plan, $ per 1,000 calls and its page. It takes an API's slug, never a provider's: a provider's plans are in datacircle_search_plans. One provider may hold several of the best plans. perThousand is a plan's price of 1,000 items in dollars, pay the plan's whole price in its currency.",
    @search_plans =>
      "Searches every plan on Datacircle's sheet (https://datacircle.dev), or one API's, by provider or plan name, sorted by score, provider or price. A provider's plans: its name as query, like bright data, and sort price for its cheapest. Gives how many were found and up to limit of them. perThousand is a plan's price of 1,000 items in dollars, pay the plan's whole price in its currency.",
    @provider =>
      "Gives the APIs one provider sells and its rank on each on Datacircle's benchmark (https://datacircle.dev), with its best plan there, its best rank first. total counts the APIs it sells, ranked those where it has a rank (its place among the API's providers, 1 the best)."
  }

  # The keys of each answer in the order a model reads them: what it says in words and its counts first, the others
  # from A to Z, the lists last.
  @key_order ~w(about note error api slug provider total ranked offset rank plan score perThousand notFoundPerThousand
                billing pay currency providers best page sheetPage bestPage)
  @lists ~w(plans apis)
  @key_rank (@key_order ++ @lists) |> Enum.with_index() |> Map.new()

  @doc """
  The four tools, for `ReqLLM.generate_text/3`'s and `ReqLLM.stream_text/3`'s `:tools` beside your own.
  """
  @spec tools(keyword()) :: [ReqLLM.Tool.t()]
  def tools(opts \\ []), do: Enum.map(@names, &tool(&1, opts))

  @doc """
  One of the four tools by its name: #{Enum.map_join(@names, ", ", &"`#{&1}`")}.
  """
  @spec tool(String.t(), keyword()) :: ReqLLM.Tool.t()
  def tool(name, opts \\ []) when name in @names do
    client = Client.new(opts)

    ReqLLM.Tool.new!(
      name: name,
      description: @about[name],
      parameter_schema: parameters(name),
      callback: fn args -> run(client, name, stringify(args)) end
    )
  end

  @doc """
  The four tools' names.
  """
  @spec names() :: [String.t()]
  def names, do: @names

  @doc """
  Whether a tool call's name is one of the four.

      iex> ReqLLMDatacircle.handles?("datacircle_best_plans")
      true
      iex> ReqLLMDatacircle.handles?("get_weather")
      false
  """
  @spec handles?(String.t()) :: boolean()
  def handles?(name), do: name in @names

  @doc """
  Runs one tool by its name with a model's arguments, a map or its JSON, and gives what the model reads:
  `{:ok, json}`, or `{:error, json}` with `{"error": "..."}`.
  """
  @spec call(String.t(), map() | String.t() | nil, keyword()) :: {:ok, String.t()} | {:error, String.t()}
  def call(name, args, opts \\ []) do
    result =
      with {:ok, args} <- arguments(name, args), do: run(Client.new(opts), name, args)

    case result do
      {:ok, json} -> {:ok, json}
      {:error, %Error{message: message}} -> {:error, for_model(%{"error" => message})}
    end
  end

  @doc """
  Every API on Datacircle, the ones whose name holds the most of `"query"`'s words first: `%{"total", "apis"}`.
  """
  @spec list_apis(map(), keyword()) :: {:ok, map()} | {:error, Error.t()}
  def list_apis(args \\ %{}, opts \\ []), do: Logic.list_apis(Client.new(opts), stringify(args))

  @doc """
  An API's plans best first by score, `"slug"` its slug like `"email-finder"`: the API's answer, each plan's keys
  that choose it.
  """
  @spec best_plans(map(), keyword()) :: {:ok, map()} | {:error, Error.t()}
  def best_plans(args, opts \\ []), do: Logic.best_plans(Client.new(opts), stringify(args))

  @doc """
  The plans whose provider's or plan's name holds `"query"`'s words, of every API or of `"api"`'s, sorted by
  `"sort"`: `"score"`, `"provider"` or `"price"`.
  """
  @spec search_plans(map(), keyword()) :: {:ok, map()} | {:error, Error.t()}
  def search_plans(args \\ %{}, opts \\ []), do: Logic.search_plans(Client.new(opts), stringify(args))

  @doc """
  The APIs one provider sells and its rank on each, `"slug"` its slug or name.
  """
  @spec provider(map(), keyword()) :: {:ok, map()} | {:error, Error.t()}
  def provider(args, opts \\ []), do: Logic.provider(Client.new(opts), stringify(args))

  defp run(client, name, args) do
    result =
      case name do
        @list_apis -> Logic.list_apis(client, args)
        @best_plans -> Logic.best_plans(client, args)
        @search_plans -> Logic.search_plans(client, args)
        @provider -> Logic.provider(client, args)
      end

    with {:ok, answer} <- result, do: {:ok, for_model(answer)}
  end

  # A model's arguments as one tool takes them: nil or an empty text is no argument, anything else that is no JSON
  # object is told back as such.
  defp arguments(name, _args) when name not in @names do
    {:error,
     Error.new(:advice, "No Datacircle tool is named #{inspect(name)}: its tools are #{Enum.join(@names, ", ")}")}
  end

  defp arguments(_name, args) when args in [nil, ""], do: {:ok, %{}}
  defp arguments(_name, %{} = args), do: {:ok, stringify(args)}

  defp arguments(name, args) when is_binary(args) do
    case Jason.decode(args) do
      {:ok, nil} -> {:ok, %{}}
      {:ok, %{} = args} -> {:ok, args}
      _ -> {:error, Error.new(:advice, ~s(#{name} takes its arguments as a JSON object, like {"limit": 3}))}
    end
  end

  defp arguments(name, _args), do: arguments(name, "[]")

  defp stringify(args), do: Map.new(args, fn {key, value} -> {to_string(key), value} end)

  defp parameters(@list_apis) do
    object(%{
      "query" =>
        text(
          "Words of the API's name or slug, like email or linkedin profile: the APIs that hold the most of them come first. The sheet's order when left out"
        ),
      "limit" => count(1, 200, 10, "How many APIs to give, 1 to 200. 10 when left out")
    })
  end

  defp parameters(@best_plans) do
    object(
      %{
        "slug" => text("The API's slug, like email-finder or linkedin-profile, as datacircle_list_apis gives it"),
        "limit" => count(1, 50, 10, "How many plans to give, 1 to 50. 10 when left out")
      },
      ["slug"]
    )
  end

  defp parameters(@search_plans) do
    object(%{
      "api" =>
        text(
          "Only this API's plans: its name or slug, like email-finder. A provider's name goes in query, never here. Every API when left out"
        ),
      "query" => text("Words that must all appear in the provider's or plan's name, like bright data"),
      "sort" => %{
        "type" => "string",
        "enum" => ["score", "provider", "price"],
        "default" => "score",
        "description" => "score (best first, the default), provider (A to Z) or price ($ per 1,000, lowest first)"
      },
      "limit" => count(1, 50, 10, "How many plans to give, 1 to 50. 10 when left out"),
      "offset" => count(0, nil, 0, "How many found plans to skip first. 0 when left out")
    })
  end

  defp parameters(@provider) do
    object(
      %{
        "slug" => text("The provider's slug, like bright-data, or its name, like Bright Data: the name is made a slug"),
        "limit" => count(1, 200, 10, "How many of its APIs to give, its best rank first, 1 to 200. 10 when left out")
      },
      ["slug"]
    )
  end

  defp text(about), do: %{"type" => "string", "description" => about}

  defp count(low, high, default, about) do
    field = %{"type" => "integer", "minimum" => low, "default" => default, "description" => about}
    if high, do: Map.put(field, "maximum", high), else: field
  end

  defp object(properties, required \\ []) do
    schema = %{"type" => "object", "properties" => properties}
    if required == [], do: schema, else: Map.put(schema, "required", required)
  end

  @doc false
  # An answer as the JSON a model reads, its keys in `@key_order`, the others after them from A to Z, `@lists` last.
  def for_model(answer), do: answer |> ordered() |> Jason.encode!()

  defp ordered(%{} = map) do
    map
    |> Enum.sort_by(fn {key, _} -> {Map.get(@key_rank, key, length(@key_order) - 0.5), key} end)
    |> Enum.map(fn {key, value} -> {key, ordered(value)} end)
    |> Jason.OrderedObject.new()
  end

  defp ordered(list) when is_list(list), do: Enum.map(list, &ordered/1)
  defp ordered(value), do: value
end
