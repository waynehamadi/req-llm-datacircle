# generate_text on a model of yours with the four tools, each call and its answer printed, until the model calls none:
#
#     mix run examples/model.exs ollama http://localhost:11434/v1 qwen2.5:3b "Which 3 providers are best for an email finder API?"
#     OPENAI_API_KEY=... mix run examples/model.exs openai https://api.openai.com/v1 gpt-5-mini "..."
#
# `ollama` runs ReqLLM's Ollama provider on <url>, `openai` its OpenAI provider. STREAM=1 runs stream_text instead.

alias ReqLLM.Context

[kind, url, id, question] = System.argv()

{provider, opts} =
  case kind do
    "ollama" -> {:ollama, []}
    "openai" -> {:openai, [api_key: System.get_env("OPENAI_API_KEY", "none")]}
  end

model = ReqLLM.model!(%{id: id, provider: provider, base_url: String.trim_trailing(url, "/")})
tools = ReqLLMDatacircle.tools()
opts = [tools: tools, receive_timeout: 600_000] ++ opts

generate = fn context ->
  if System.get_env("STREAM") == "1" do
    {:ok, stream} = ReqLLM.stream_text(model, context, opts)
    ReqLLM.StreamResponse.to_response(stream)
  else
    ReqLLM.generate_text(model, context, opts)
  end
end

loop = fn loop, context, steps ->
  {:ok, response} = generate.(context)

  case ReqLLM.Response.tool_calls(response) do
    calls when calls != [] and steps > 0 ->
      for call <- calls do
        %{name: name, arguments: arguments} = ReqLLM.ToolCall.to_map(call)
        IO.puts("call #{name} #{Jason.encode!(arguments)}")
      end

      context = Context.execute_and_append_tools(response.context, calls, tools)

      for message <- Enum.take(context.messages, -length(calls)) do
        text = Enum.map_join(message.content, "", &(&1.text || ""))

        IO.puts(
          "#{if message.metadata[:is_error], do: "error", else: "answer"} #{message.name}: #{String.slice(text, 0, 400)}"
        )
      end

      loop.(loop, context, steps - 1)

    _ ->
      response
  end
end

response = loop.(loop, Context.new([Context.user(question)]), 6)
IO.puts("\n" <> (ReqLLM.Response.text(response) || ""))
