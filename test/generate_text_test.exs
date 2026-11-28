defmodule ReqLLMDatacircle.GenerateTextTest do
  # ReqLLM.generate_text/3 and stream_text/3 on a scripted model on 127.0.0.1, through ReqLLM's own OpenAI, Ollama and
  # Anthropic providers: the model calls all four tools, one of them wrong, beside an app's own, the app's tool loop
  # runs them with ReqLLM.Context.execute_and_append_tools/3, and the model reads their answers.
  use ExUnit.Case, async: true

  alias ReqLLM.Context
  alias ReqLLMDatacircle.{StubApi, TestServer}

  @calls [
    {"call_1", "datacircle_list_apis", %{"query" => "email"}},
    {"call_2", "datacircle_best_plans", %{"slug" => "email-finder", "limit" => 2}},
    {"call_3", "datacircle_search_plans", %{"query" => "bright data", "sort" => "price"}},
    {"call_4", "datacircle_provider", %{"slug" => "Bright Data"}},
    {"call_5", "datacircle_best_plans", %{"slug" => "Bright Data"}},
    {"call_6", "app_clock", %{}}
  ]

  @answer "Emelia is the best email finder."
  @question "Who is best for finding work emails, and where does Bright Data rank?"

  setup do
    api = TestServer.start(&StubApi.handle/1)
    clock = ReqLLM.tool(name: "app_clock", description: "The time now", callback: fn _ -> {:ok, "12:00"} end)
    %{tools: ReqLLMDatacircle.tools(base_url: api.url <> "/v1") ++ [clock]}
  end

  # An app's tool loop: the model's tool calls run and appended, the model asked again, until it calls none.
  defp run(model, tools, opts \\ [], steps \\ 4) do
    {:ok, response} = ReqLLM.generate_text(model, Context.new([Context.user(@question)]), [tools: tools] ++ opts)
    loop(model, response, tools, opts, steps)
  end

  defp loop(model, response, tools, opts, steps) do
    case ReqLLM.Response.tool_calls(response) do
      [] ->
        response

      calls when steps > 0 ->
        context = Context.execute_and_append_tools(response.context, calls, tools)
        {:ok, response} = ReqLLM.generate_text(model, context, [tools: tools] ++ opts)
        loop(model, response, tools, opts, steps - 1)
    end
  end

  # The model's requests: the first one's tools, the second one's.
  defp model_requests(path) do
    receive do
      {:request, %{path: ^path} = first} ->
        receive do
          {:request, %{path: ^path} = second} -> {Jason.decode!(first.body), Jason.decode!(second.body)}
        after
          5_000 -> flunk("no second request of the model")
        end
    after
      5_000 -> flunk("no request of the model")
    end
  end

  defp assert_answers(response, results) do
    assert ReqLLM.Response.text(response) == @answer

    assert Jason.decode!(results["call_1"])["apis"] |> Enum.map(& &1["slug"]) == ["email-finder", "email-verification"]
    assert [%{"provider" => "Emelia", "rank" => 1}, _] = Jason.decode!(results["call_2"])["plans"]
    assert %{"total" => 2, "plans" => [%{"perThousand" => 1.5} | _]} = Jason.decode!(results["call_3"])
    assert Jason.decode!(results["call_4"])["about"] =~ "Bright Data has plans on 3 APIs"
    assert Jason.decode!(results["call_5"])["error"] =~ "Bright Data is a provider, not an API"
    assert results["call_6"] == "12:00"

    tool_messages = Enum.filter(response.context.messages, &(&1.role == :tool))
    assert Enum.find(tool_messages, &(&1.tool_call_id == "call_5")).metadata[:is_error]
    refute Enum.find(tool_messages, &(&1.tool_call_id == "call_2")).metadata[:is_error]
  end

  defp text(content) when is_binary(content), do: content
  defp text(parts) when is_list(parts), do: Enum.map_join(parts, "", &text/1)
  defp text(%{"text" => text}), do: text
  defp text(nil), do: ""

  describe "an OpenAI-compatible model" do
    defp openai_model(stream) do
      TestServer.start(fn request ->
        body = Jason.decode!(request.body)
        answered = Enum.any?(body["messages"], &(&1["role"] == "tool"))

        message =
          if answered do
            %{"role" => "assistant", "content" => @answer}
          else
            calls =
              @calls
              |> Enum.with_index()
              |> Enum.map(fn {{id, name, args}, index} ->
                %{
                  "index" => index,
                  "id" => id,
                  "type" => "function",
                  "function" => %{"name" => name, "arguments" => Jason.encode!(args)}
                }
              end)

            %{"role" => "assistant", "content" => nil, "tool_calls" => calls}
          end

        finish = if answered, do: "stop", else: "tool_calls"
        usage = %{"prompt_tokens" => 10, "completion_tokens" => 5, "total_tokens" => 15}

        if stream do
          chunk = fn delta, finish ->
            Jason.encode!(%{
              "id" => "1",
              "object" => "chat.completion.chunk",
              "created" => 1,
              "model" => "scripted",
              "choices" => [%{"index" => 0, "delta" => delta, "finish_reason" => finish}]
            })
          end

          events = [chunk.(message, nil), chunk.(%{}, finish), "[DONE]"]
          {200, [{"content-type", "text/event-stream"}], Enum.map_join(events, "", &"data: #{&1}\n\n")}
        else
          {200, [{"content-type", "application/json"}],
           %{
             "id" => "1",
             "object" => "chat.completion",
             "created" => 1,
             "model" => "scripted",
             "choices" => [%{"index" => 0, "message" => message, "finish_reason" => finish}],
             "usage" => usage
           }}
        end
      end)
    end

    defp assert_openai_requests(response) do
      {first, second} = model_requests("/v1/chat/completions")

      tools = Map.new(first["tools"], &{&1["function"]["name"], &1["function"]})
      assert Enum.sort(Map.keys(tools)) == Enum.sort(ReqLLMDatacircle.names() ++ ["app_clock"])
      assert tools["datacircle_best_plans"]["parameters"]["required"] == ["slug"]
      assert tools["datacircle_list_apis"]["description"] =~ "https://datacircle.dev"

      results =
        for %{"role" => "tool"} = message <- second["messages"],
            into: %{},
            do: {message["tool_call_id"], text(message["content"])}

      assert_answers(response, results)
    end

    test "on ReqLLM's OpenAI provider", %{tools: tools} do
      server = openai_model(false)
      model = ReqLLM.model!(%{id: "scripted", provider: :openai, base_url: server.url <> "/v1"})
      response = run(model, tools, api_key: "scripted")
      assert_openai_requests(response)
    end

    test "on ReqLLM's Ollama provider", %{tools: tools} do
      server = openai_model(false)
      model = ReqLLM.model!(%{id: "scripted", provider: :ollama, base_url: server.url <> "/v1"})
      response = run(model, tools)
      assert_openai_requests(response)
    end

    test "streamed, by stream_text", %{tools: tools} do
      server = openai_model(true)
      model = ReqLLM.model!(%{id: "scripted", provider: :openai, base_url: server.url <> "/v1"})
      opts = [tools: tools, api_key: "scripted"]

      {:ok, stream} = ReqLLM.stream_text(model, Context.new([Context.user(@question)]), opts)
      {:ok, response} = ReqLLM.StreamResponse.to_response(stream)
      calls = ReqLLM.Response.tool_calls(response)
      assert length(calls) == 6

      context = Context.execute_and_append_tools(response.context, calls, tools)
      {:ok, stream} = ReqLLM.stream_text(model, context, opts)
      {:ok, response} = ReqLLM.StreamResponse.to_response(stream)
      assert_openai_requests(response)
    end
  end

  test "on ReqLLM's Anthropic provider", %{tools: tools} do
    server =
      TestServer.start(fn request ->
        body = Jason.decode!(request.body)

        answered =
          Enum.any?(body["messages"], fn message ->
            is_list(message["content"]) and Enum.any?(message["content"], &(&1["type"] == "tool_result"))
          end)

        {content, stop} =
          if answered do
            {[%{"type" => "text", "text" => @answer}], "end_turn"}
          else
            {for({id, name, args} <- @calls, do: %{"type" => "tool_use", "id" => id, "name" => name, "input" => args}),
             "tool_use"}
          end

        {200, [{"content-type", "application/json"}],
         %{
           "id" => "msg_1",
           "type" => "message",
           "role" => "assistant",
           "model" => "scripted",
           "content" => content,
           "stop_reason" => stop,
           "usage" => %{"input_tokens" => 10, "output_tokens" => 5}
         }}
      end)

    model = ReqLLM.model!(%{id: "scripted", provider: :anthropic, base_url: server.url})
    response = run(model, tools, api_key: "scripted", max_tokens: 1000)

    {first, second} = model_requests("/v1/messages")
    tools_sent = Map.new(first["tools"], &{&1["name"], &1})
    assert Enum.sort(Map.keys(tools_sent)) == Enum.sort(ReqLLMDatacircle.names() ++ ["app_clock"])
    assert tools_sent["datacircle_provider"]["input_schema"]["required"] == ["slug"]

    results =
      for %{"content" => [_ | _] = content} <- second["messages"],
          %{"type" => "tool_result"} = result <- content,
          into: %{},
          do: {result["tool_use_id"], text(result["content"])}

    assert_answers(response, results)
  end
end
