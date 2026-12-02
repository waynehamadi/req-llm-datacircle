defmodule ReqLLMDatacircle.ToolsTest do
  # Each tool by its name through ReqLLM.Tool.execute/2, and through ReqLLM.Context.execute_and_append_tools/3, the
  # call an app's tool loop makes, on a stub API.
  use ExUnit.Case, async: true

  alias ReqLLM.Context
  alias ReqLLMDatacircle.{Error, StubApi, TestServer}

  doctest ReqLLMDatacircle

  setup do
    server = TestServer.start(&StubApi.handle/1)
    tools = ReqLLMDatacircle.tools(base_url: server.url <> "/v1")
    %{url: server.url <> "/v1", tools: tools, by_name: Map.new(tools, &{&1.name, &1})}
  end

  defp execute(by_name, name, args) do
    case ReqLLM.Tool.execute(by_name[name], args) do
      {:ok, text} -> {:ok, Jason.decode!(text)}
      {:error, %Error{message: message}} -> {:error, message}
    end
  end

  # What the model reads of one call, as an app's tool loop appends it: whether it is an error, and its JSON.
  defp model_reads(tools, name, args) do
    call = ReqLLM.ToolCall.new("call_1", name, Jason.encode!(args))
    %Context{messages: [message]} = Context.execute_and_append_tools(Context.new([]), [call], tools)
    assert message.role == :tool and message.tool_call_id == "call_1"
    {message.metadata[:is_error] == true, message.content |> Enum.map_join("", & &1.text) |> Jason.decode!()}
  end

  test "the four tools, as a model is sent them" do
    tools = ReqLLMDatacircle.tools()
    assert Enum.map(tools, & &1.name) == ReqLLMDatacircle.names()

    for tool <- tools do
      assert %ReqLLM.Tool{} = tool
      assert tool.description =~ "https://datacircle.dev"
      assert tool.parameter_schema["type"] == "object"

      for provider <- [:openai, :anthropic, :google, :amazon_bedrock_converse],
          do: assert(is_map(ReqLLM.Tool.to_schema(tool, provider)))
    end

    assert %{"function" => %{"name" => "datacircle_best_plans", "parameters" => %{"required" => ["slug"]}}} =
             ReqLLM.Tool.to_schema(ReqLLMDatacircle.tool("datacircle_best_plans"), :openai)

    assert %{"input_schema" => %{"properties" => %{"sort" => %{"enum" => ["score", "provider", "price"]}}}} =
             ReqLLM.Tool.to_schema(ReqLLMDatacircle.tool("datacircle_search_plans"), :anthropic)
  end

  test "datacircle_list_apis: the APIs whose name holds the most words first", %{by_name: by_name} do
    assert {:ok, %{"total" => 2, "apis" => [first, second]}} =
             execute(by_name, "datacircle_list_apis", %{"query" => "email validation"})

    assert first["slug"] == "email-verification"
    assert second["slug"] == "email-finder"
    assert_received {:request, %{path: "/v1/apis", headers: %{"user-agent" => "req-llm-datacircle/" <> _}}}

    assert {:ok, %{"total" => 3, "apis" => [_]}} = execute(by_name, "datacircle_list_apis", %{"limit" => "1"})
    assert {:ok, %{"total" => 3}} = execute(by_name, "datacircle_list_apis", %{})

    assert {:ok, %{"total" => 2, "note" => "No API's name holds every word of \"Bright email\"" <> _}} =
             execute(by_name, "datacircle_list_apis", %{query: "Bright email"})
  end

  test "datacircle_best_plans: each plan's keys that choose it", %{by_name: by_name} do
    assert {:ok, %{"api" => "Employee email", "plans" => [plan, _]} = answer} =
             execute(by_name, "datacircle_best_plans", %{"slug" => "email-finder", "limit" => 2})

    assert answer["bestPage"] == "https://datacircle.dev/best-email-finder-api"
    assert plan["provider"] == "Emelia" and plan["rank"] == 1 and plan["perThousand"] == 4.99
    refute Map.has_key?(plan, "use")
    assert_received {:request, %{path: "/v1/apis/email-finder/best", query: %{"limit" => "2"}}}

    # A name, the API's slug made of it, which /v1 takes as the API's.
    assert {:ok, %{"slug" => "email-finder"}} =
             execute(by_name, "datacircle_best_plans", %{"slug" => "Employee Email"})

    assert_received {:request, %{path: "/v1/apis/employee-email/best"}}
  end

  test "datacircle_best_plans: a provider sent as the API, no slug", %{by_name: by_name} do
    assert {:error, error} = execute(by_name, "datacircle_best_plans", %{"slug" => "Bright Data"})
    assert error =~ "Bright Data is a provider, not an API: datacircle_provider with slug bright-data"
    assert_received {:request, %{path: "/v1/providers/bright-data", query: %{"plans" => "none"}}}

    assert {:error, error} = execute(by_name, "datacircle_best_plans", %{"slug" => "nothing"})
    assert error =~ "no API has the slug nothing. datacircle_list_apis gives every API's slug."

    assert {:error, "Give an API's slug" <> _} = execute(by_name, "datacircle_best_plans", %{"slug" => "--"})
    assert {:error, "Give an API's slug" <> _} = execute(by_name, "datacircle_best_plans", %{})
    refute_received {:request, %{path: "/v1/apis/-" <> _}}
  end

  test "datacircle_search_plans: by name, sorted, a page of them", %{by_name: by_name} do
    assert {:ok, %{"total" => 2, "plans" => [cheapest, _]}} =
             execute(by_name, "datacircle_search_plans", %{"query" => "bright data", "sort" => "price"})

    assert cheapest["provider"] == "Bright Data"
    assert_received {:request, %{path: "/v1/plans", query: %{"query" => "bright data", "sort" => "price"}}}

    assert {:ok, %{"total" => 3, "offset" => 1, "plans" => [plan]}} =
             execute(by_name, "datacircle_search_plans", %{"api" => "email-finder", "limit" => 1, "offset" => 1.0})

    assert plan["rank"] == 2
  end

  test "datacircle_search_plans: an API's name in another case, as /v1 takes it", %{by_name: by_name} do
    assert {:ok, %{"total" => 3}} = execute(by_name, "datacircle_search_plans", %{"api" => "Email-finder"})
    assert_received {:request, %{path: "/v1/plans", query: %{"api" => "Email-finder"}}}
    refute_received {:request, _}
  end

  test "datacircle_search_plans: a provider sent as the API, a slug as a name", %{by_name: by_name} do
    assert {:ok, %{"total" => 2, "note" => note}} =
             execute(by_name, "datacircle_search_plans", %{"api" => "Bright Data"})

    assert note == "No API is named \"Bright Data\": these are the plans whose provider or plan name holds it."

    assert {:error, "No API is named \"Bright Data\". datacircle_list_apis" <> _} =
             execute(by_name, "datacircle_search_plans", %{"api" => "Bright Data", "query" => "growth"})

    assert {:ok, %{"total" => 2, "note" => note}} =
             execute(by_name, "datacircle_search_plans", %{"query" => "bright-data"})

    assert note =~ "these are the plans whose name holds \"bright data\""
  end

  test "datacircle_provider: its best rank first, the counts in words", %{by_name: by_name} do
    assert {:ok, answer} = execute(by_name, "datacircle_provider", %{"slug" => "Bright Data"})
    assert answer["total"] == 3 and answer["ranked"] == 2

    assert answer["about"] ==
             "Bright Data has plans on 3 APIs on Datacircle and a rank on 2 of them (1 is the best). Its best rank: 1, on Email validation."

    assert Enum.map(answer["apis"], & &1["slug"]) == ["email-verification", "email-finder", "linkedin-profile"]

    assert Enum.at(answer["apis"], 1)["best"] == %{
             "plan" => "Pay as you go",
             "score" => 70.1,
             "perThousand" => 1.5,
             "page" => "p2"
           }

    # Each API's best plan alone is asked, its count of plans from planCount.
    assert Enum.at(answer["apis"], 1)["plans"] == 2
    assert List.last(answer["apis"])["plans"] == 1
    assert_received {:request, %{path: "/v1/providers/bright-data", query: %{"plans" => "best"}}}

    assert {:ok, %{"apis" => [_]}} = execute(by_name, "datacircle_provider", %{"slug" => "bright-data", "limit" => 1})

    assert {:error, error} = execute(by_name, "datacircle_provider", %{"slug" => "Nobody"})
    assert error =~ "no provider has the slug nobody"
    assert error =~ "datacircle_search_plans with words of its name as query"
  end

  test "what the model reads: the words and counts first, the lists last", %{by_name: by_name} do
    {:ok, text} = ReqLLM.Tool.execute(by_name["datacircle_provider"], %{"slug" => "bright-data"})
    assert text =~ ~r/^\{"about":"Bright Data has plans on 3 APIs/
    assert text =~ ~r/"apis":\[.*\]\}$/
  end

  test "an app's tool loop: the answer, or the error the model reads", %{tools: tools} do
    assert {false, %{"plans" => [%{"provider" => "Emelia"}]}} =
             model_reads(tools, "datacircle_best_plans", %{"slug" => "email-finder", "limit" => 1})

    assert {true, %{"error" => error}} = model_reads(tools, "datacircle_best_plans", %{"slug" => "Bright Data"})
    assert error =~ "Bright Data is a provider, not an API"

    assert {true, %{"error" => "limit must be a whole number"}} =
             model_reads(tools, "datacircle_list_apis", %{"limit" => [1]})

    # The calls a model gets wrong, told back by ReqLLM itself: arguments that are no JSON object, a tool of no one.
    call = ReqLLM.ToolCall.new("call_2", "datacircle_list_apis", "[1]")
    %Context{messages: [message]} = Context.execute_and_append_tools(Context.new([]), [call], tools)
    assert message.metadata[:is_error]
  end

  test "call/3: a model's arguments as JSON, a map or nothing", %{url: url} do
    assert {:ok, text} =
             ReqLLMDatacircle.call("datacircle_best_plans", ~s({"slug": "email-finder", "limit": 1}), base_url: url)

    assert %{"plans" => [_]} = Jason.decode!(text)
    assert {:ok, _} = ReqLLMDatacircle.call("datacircle_list_apis", nil, base_url: url)
    assert {:ok, _} = ReqLLMDatacircle.call("datacircle_list_apis", "", base_url: url)
    assert {:ok, _} = ReqLLMDatacircle.call("datacircle_list_apis", %{limit: 1}, base_url: url)

    assert {:error, ~s({"error":"datacircle_list_apis takes its arguments as a JSON object, like {\\"limit\\": 3}"})} =
             ReqLLMDatacircle.call("datacircle_list_apis", "[1]", base_url: url)

    assert {:error, text} = ReqLLMDatacircle.call("get_weather", %{}, base_url: url)
    assert text =~ "No Datacircle tool is named \\\"get_weather\\\""

    assert {:error, ~s({"error":"limit must be a whole number"})} =
             ReqLLMDatacircle.call("datacircle_list_apis", %{"limit" => [1]}, base_url: url)
  end

  test "the typed calls: the JSON, or an Error", %{url: url} do
    assert {:ok, %{"plans" => [%{"provider" => "Emelia"}]}} =
             ReqLLMDatacircle.best_plans(%{slug: "email-finder", limit: 1}, base_url: url)

    assert {:ok, %{"total" => 3}} = ReqLLMDatacircle.list_apis(%{}, base_url: url)
    assert {:ok, %{"total" => 2}} = ReqLLMDatacircle.search_plans(%{query: "bright"}, base_url: url)

    assert {:error, %Error{reason: :api, status: 404} = error} = ReqLLMDatacircle.provider(%{slug: "x"}, base_url: url)
    refute Error.retryable?(error)
  end

  test "asks a compressed answer and unpacks a gzipped one" do
    answer =
      Jason.encode!(%{
        "total" => 1,
        "offset" => 0,
        "plans" => [StubApi.plan("Employee email", 1, "Emelia", "Growth", 76.6, 4.99)]
      })

    server =
      TestServer.start(fn _ ->
        {200, [{"content-type", "application/json"}, {"content-encoding", "gzip"}], :zlib.gzip(answer)}
      end)

    assert {:ok, %{"plans" => [%{"provider" => "Emelia", "perThousand" => 4.99}]}} =
             ReqLLMDatacircle.search_plans(%{query: "emelia"}, base_url: server.url <> "/v1")

    assert_received {:request, %{headers: %{"accept-encoding" => accepted}}}
    assert "gzip" in String.split(accepted, ~r/,\s*/)
  end

  describe "failures" do
    defp failing(handler) do
      server = TestServer.start(handler)
      ReqLLMDatacircle.tool("datacircle_list_apis", base_url: server.url <> "/v1", receive_timeout: 300)
    end

    defp error_of(tool) do
      assert {:error, %Error{} = error} = ReqLLM.Tool.execute(tool, %{})
      error
    end

    test "an HTML 502 of a proxy" do
      tool = failing(fn _ -> {502, [{"content-type", "text/html"}], "<html>Bad gateway</html>"} end)
      assert %Error{reason: :status, status: 502} = error = error_of(tool)
      assert error.message == "Datacircle's API answered 502: try again later"
      assert to_string(error) == error.message
      assert Error.retryable?(error)
    end

    test "a 400 that is no JSON" do
      tool = failing(fn _ -> {400, [], "bad"} end)
      assert %Error{message: "Datacircle's API answered 400"} = error_of(tool)
    end

    test "a 200 that is no JSON" do
      tool = failing(fn _ -> {200, [{"content-type", "text/html"}], "<html></html>"} end)
      assert %Error{reason: :decode, message: "Datacircle's API answered no JSON" <> _} = error_of(tool)
    end

    test "a 429 waited once as its Retry-After says" do
      counter = :counters.new(1, [])

      tool =
        failing(fn request ->
          :counters.add(counter, 1, 1)

          if :counters.get(counter, 1) == 1,
            do: {429, [{"retry-after", "1"}], %{"error" => "more than 60 calls a minute"}},
            else: StubApi.handle(request)
        end)

      started = System.monotonic_time(:millisecond)
      assert {:ok, _} = ReqLLM.Tool.execute(tool, %{})
      assert System.monotonic_time(:millisecond) - started >= 1_000
      assert :counters.get(counter, 1) == 2
    end

    test "a second 429: the API's words" do
      tool = failing(fn _ -> {429, [{"retry-after", "1"}], %{"error" => "more than 60 calls a minute"}} end)
      assert %Error{reason: :api, status: 429, message: "more than 60 calls a minute"} = error = error_of(tool)
      assert Error.retryable?(error)
    end

    test "the API down" do
      url = TestServer.closed_url()
      assert {:error, text} = ReqLLMDatacircle.call("datacircle_list_apis", %{}, base_url: url)
      assert Jason.decode!(text)["error"] =~ "Datacircle's API could not be reached"
      assert {:error, %Error{reason: :network} = error} = ReqLLMDatacircle.list_apis(%{}, base_url: url)
      assert Error.retryable?(error)
    end

    test "no answer in time" do
      tool = failing(fn request -> {:sleep, 1_000, StubApi.handle(request)} end)

      assert %Error{reason: :timeout, message: "Datacircle's API did not answer in time: try again later"} =
               error_of(tool)
    end
  end
end
