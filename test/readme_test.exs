defmodule ReqLLMDatacircle.ReadmeTest do
  # The README's Elixir code: each block is valid Elixir, the block that calls a tool yourself runs on the live API,
  # and so does the generate_text block's module, on a scripted model.
  use ExUnit.Case, async: true

  alias ReqLLMDatacircle.TestServer

  @blocks Regex.scan(~r/```elixir\n(.*?)```/s, File.read!("README.md"), capture: :all_but_first) |> List.flatten()

  test "each block is valid Elixir" do
    assert length(@blocks) == 4
    for block <- @blocks, do: assert({:ok, _} = Code.string_to_quoted(block))
  end

  @tag :live
  test "the block that calls a tool yourself" do
    block = Enum.find(@blocks, &(&1 =~ "ReqLLMDatacircle.call("))
    {_, binding} = Code.eval_string(block)
    assert binding[:text] =~ ~s("slug":"email-finder")
    assert [%{"rank" => 1} | _] = binding[:plans]
  end

  @tag :live
  test "the generate_text block's module" do
    block = Enum.find(@blocks, &(&1 =~ "defmodule MyApp.Ask"))
    [module, _call] = String.split(block, "\nIO.puts(")
    Code.eval_string(module)

    model =
      TestServer.start(fn request ->
        body = Jason.decode!(request.body)

        message =
          case Enum.find(body["messages"], &(&1["role"] == "tool")) do
            nil ->
              call = %{"name" => "datacircle_best_plans", "arguments" => ~s({"slug": "email-finder", "limit": 3})}

              %{
                "role" => "assistant",
                "content" => nil,
                "tool_calls" => [%{"id" => "c1", "type" => "function", "function" => call}]
              }

            tool ->
              [%{"provider" => provider} | _] = tool["content"] |> text() |> Jason.decode!() |> Map.fetch!("plans")
              %{"role" => "assistant", "content" => "#{provider} is the best."}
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

    answer = apply(MyApp.Ask, :ask, [%{id: "scripted", provider: :ollama, base_url: model.url <> "/v1"}, "Who?"])
    assert answer =~ ~r/^\S.* is the best\.$/
  end

  defp text(content) when is_binary(content), do: content
  defp text(parts) when is_list(parts), do: Enum.map_join(parts, "", & &1["text"])
end
