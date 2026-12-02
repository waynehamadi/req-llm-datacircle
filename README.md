# Datacircle tools for ReqLLM

Find the best GTM APIs. We benchmark all the GTM APIs and we put the results on our website: https://datacircle.dev

This Elixir package gives [ReqLLM](https://github.com/agentjido/req_llm) four tools on Datacircle's open API, https://api.datacircle.dev/v1. You need no key and no account.

| Tool | What it gives | Call |
| --- | --- | --- |
| `datacircle_list_apis` | Every GTM API on Datacircle, with the API's slug, number of plans, number of providers and best plan | `GET /apis` |
| `datacircle_best_plans` | One API's plans, sorted by score out of 100, best first. Each plan comes with a rank and a price per 1,000 calls | `GET /apis/{slug}/best` |
| `datacircle_search_plans` | Plans that match a provider or plan name, on all APIs or on one API. Sort by score, provider or price | `GET /plans` |
| `datacircle_provider` | The APIs a provider sells, and the provider's rank on each API | `GET /providers/{slug}` |

## Install

Add it to your `mix.exs` deps, then run `mix deps.get`:

```elixir
{:req_llm_datacircle, github: "waynehamadi/req-llm-datacircle", tag: "v0.1.1"}
```

It works with req_llm 1.22 to 1.31 and Elixir 1.17 or later.

## Use it with generate_text

`ReqLLMDatacircle.tools()` gives the four tools as `ReqLLM.Tool` structs. Pass them to `generate_text` beside your own, then run the model's tool calls and ask it again until it calls none:

```elixir
defmodule MyApp.Ask do
  alias ReqLLM.Context

  def ask(model, question) do
    loop(model, Context.new([Context.user(question)]), ReqLLMDatacircle.tools())
  end

  defp loop(model, context, tools) do
    {:ok, response} = ReqLLM.generate_text(model, context, tools: tools)

    case ReqLLM.Response.tool_calls(response) do
      [] -> ReqLLM.Response.text(response)
      calls -> loop(model, Context.execute_and_append_tools(response.context, calls, tools), tools)
    end
  end
end

IO.puts(MyApp.Ask.ask("openai:gpt-5-mini", "Which 3 providers are best for an email finder API?"))
```

Any model of ReqLLM works the same way, like `"anthropic:claude-sonnet-4-5"`, or `%{id: "qwen2.5:3b", provider: :ollama}` on your own Ollama. `stream_text` takes the same tools.

## Call a tool yourself

`ReqLLM.Tool.execute/2` runs one tool with the model's arguments. `call/3` runs one by its name, with the arguments as a map or as JSON, and gives the text the model reads. The typed calls give the JSON as a map:

```elixir
{:ok, text} = ReqLLM.Tool.execute(ReqLLMDatacircle.tool("datacircle_provider"), %{"slug" => "bright-data"})

{:ok, text} = ReqLLMDatacircle.call("datacircle_best_plans", %{"slug" => "email-finder", "limit" => 3})

{:ok, %{"plans" => plans}} = ReqLLMDatacircle.best_plans(%{slug: "email-finder", limit: 3})
```

`ReqLLMDatacircle.handles?(name)` tells you whether a tool call's name is one of the four.

## What a tool gives

Each tool gives back a JSON object as `{:ok, json}`. Each plan comes with its rank, provider, plan, score, price per 1,000 (`perThousand`, in dollars) and its page on datacircle.dev. That page lists every field. A tool also takes an API's or a provider's name where it asks for a slug.

When the API gives no data, like for a slug it doesn't know, a tool gives `{:error, %ReqLLMDatacircle.Error{}}`. Its message is the API's own words and what to send instead. `Context.execute_and_append_tools/3` gives the model `{"error": "..."}`, so the model can call again. A network failure is given the same way. `ReqLLMDatacircle.Error.retryable?/1` tells you whether the same call may work later.

## Settings

```elixir
ReqLLMDatacircle.tools(
  receive_timeout: 10_000,
  req_options: [connect_options: [proxy: {:http, "proxy.example.com", 8080, []}]]
)
```

`receive_timeout` is 30,000 ms when left out. `req_options` go to `Req.new/1`.

## Network

Each tool call makes one HTTPS GET request to https://api.datacircle.dev/v1, or a few when a tool tries a name again another way, and nothing else. The request holds only the tool's own arguments: no key, no config, nothing from your chats. The API takes up to 60 calls a minute from one IP address. A tool waits once, for a minute at most, when the API asks it to wait. The package stores nothing.

## Links

- Datacircle: https://datacircle.dev
- The API: https://datacircle.dev/api
- The API's spec: https://api.datacircle.dev/v1/openapi.json
- What each key means: https://datacircle.dev/fields

MIT license.
