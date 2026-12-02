defmodule ReqLLMDatacircle.LiveTest do
  # Datacircle's live API, https://api.datacircle.dev/v1: each tool by ReqLLM.Tool.execute/2, then by generate_text's
  # tool loop on a scripted model. DATACIRCLE_LIVE=1 mix test
  use ExUnit.Case, async: false

  alias ReqLLM.Context
  alias ReqLLMDatacircle.TestServer

  @moduletag :live

  @calls [
    {"call_1", "datacircle_list_apis", %{"query" => "email", "limit" => 3}},
    {"call_2", "datacircle_best_plans", %{"slug" => "email-finder", "limit" => 3}},
    {"call_3", "datacircle_search_plans",
     %{"api" => "Email-finder", "query" => "emelia", "sort" => "price", "limit" => 2}},
    {"call_4", "datacircle_provider", %{"slug" => "Bright Data", "limit" => 3}}
  ]

  defp check("call_1", answer), do: assert(%{"apis" => [%{"slug" => "email-finder"} | _]} = answer)
  defp check("call_2", answer), do: assert(%{"slug" => "email-finder", "plans" => [%{"rank" => 1} | _]} = answer)
  defp check("call_3", answer), do: assert(%{"plans" => [%{"provider" => "Emelia"} | _]} = answer)
  defp check("call_4", answer), do: assert(answer["about"] =~ ~r/^Bright Data has plans on \d+ APIs/)

  test "each tool by its own call" do
    tools = Map.new(ReqLLMDatacircle.tools(), &{&1.name, &1})

    for {id, name, args} <- @calls do
      assert {:ok, text} = ReqLLM.Tool.execute(tools[name], args)
      IO.puts("#{name} #{inspect(args)}: #{String.slice(text, 0, 300)}")
      check(id, Jason.decode!(text))
    end

    assert {:error, error} = ReqLLM.Tool.execute(tools["datacircle_best_plans"], %{"slug" => "Bright Data"})
    assert Exception.message(error) =~ "Bright Data is a provider, not an API"
  end

  test "a provider's answer asked compressed, its best plans alone, and unpacked" do
    handler = "datacircle-live-#{System.unique_integer([:positive])}"
    :telemetry.attach(handler, [:finch, :recv, :stop], &__MODULE__.received/4, self())

    try do
      assert {:ok, %{"apis" => [%{"best" => _} | _]} = answer} = ReqLLMDatacircle.provider(%{slug: "bright-data"})
      check("call_4", answer)
    after
      :telemetry.detach(handler)
    end

    assert_received {:received, request, headers}
    assert request.query =~ "plans=best"
    {"accept-encoding", accepted} = List.keyfind(request.headers, "accept-encoding", 0)
    {"content-encoding", encoding} = List.keyfind(headers, "content-encoding", 0)
    IO.puts("/providers/bright-data?#{request.query}: asked #{accepted}, answered #{encoding}")
    assert accepted =~ "gzip"
    assert encoding in ~w(gzip br zstd)
  end

  # Finch's word of each answer received: its request and the answer's headers.
  def received(_event, _measurements, meta, test), do: send(test, {:received, meta.request, meta.headers})

  test "generate_text's tool loop" do
    model =
      TestServer.start(fn request ->
        body = Jason.decode!(request.body)

        message =
          if Enum.any?(body["messages"], &(&1["role"] == "tool")) do
            %{"role" => "assistant", "content" => "Done."}
          else
            calls =
              Enum.map(@calls, fn {id, name, args} ->
                %{"id" => id, "type" => "function", "function" => %{"name" => name, "arguments" => Jason.encode!(args)}}
              end)

            %{"role" => "assistant", "content" => nil, "tool_calls" => calls}
          end

        {200, [{"content-type", "application/json"}],
         %{
           "id" => "1",
           "object" => "chat.completion",
           "created" => 1,
           "model" => "scripted",
           "choices" => [%{"index" => 0, "message" => message, "finish_reason" => "stop"}]
         }}
      end)

    model = ReqLLM.model!(%{id: "scripted", provider: :openai, base_url: model.url <> "/v1"})
    tools = ReqLLMDatacircle.tools()
    opts = [tools: tools, api_key: "scripted"]

    {:ok, response} = ReqLLM.generate_text(model, Context.new([Context.user("Which email finder is best?")]), opts)
    context = Context.execute_and_append_tools(response.context, ReqLLM.Response.tool_calls(response), tools)
    {:ok, response} = ReqLLM.generate_text(model, context, opts)
    assert ReqLLM.Response.text(response) == "Done."

    results = Enum.filter(response.context.messages, &(&1.role == :tool))
    assert length(results) == 4

    for result <- results do
      refute result.metadata[:is_error]
      check(result.tool_call_id, result.content |> Enum.map_join("", & &1.text) |> Jason.decode!())
    end
  end
end
