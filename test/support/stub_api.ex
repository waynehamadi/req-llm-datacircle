defmodule ReqLLMDatacircle.StubApi do
  @moduledoc false
  # Datacircle's API as its spec gives it, on a few APIs and plans, for ReqLLMDatacircle.TestServer.

  @apis [
    %{
      "api" => "Employee email",
      "slug" => "email-finder",
      "plans" => 3,
      "providers" => 2,
      "sheetPage" => "https://datacircle.dev/email-finder-api-pricing",
      "bestPage" => "https://datacircle.dev/best-email-finder-api",
      "best" => %{"provider" => "Emelia", "plan" => "Growth", "score" => 76.6, "perThousand" => 4.99}
    },
    %{
      "api" => "Email validation",
      "slug" => "email-verification",
      "plans" => 1,
      "providers" => 1,
      "sheetPage" => "https://datacircle.dev/email-verification-api-pricing",
      "bestPage" => "https://datacircle.dev/best-email-verification-api",
      "best" => %{"provider" => "Bright Data", "plan" => "Pay as you go", "score" => 61.0, "perThousand" => 1.5}
    },
    %{
      "api" => "Employee profile",
      "slug" => "linkedin-profile",
      "plans" => 1,
      "providers" => 1,
      "sheetPage" => "https://datacircle.dev/linkedin-profile-api-pricing",
      "bestPage" => nil,
      "best" => nil
    }
  ]

  def plan(api, rank, provider, plan, score, per_thousand) do
    %{
      "api" => api,
      "rank" => rank,
      "provider" => provider,
      "plan" => plan,
      "score" => score,
      "perThousand" => per_thousand,
      "notFoundPerThousand" => 0,
      "billing" => "monthly",
      "pay" => 49,
      "currency" => "USD",
      "page" => "https://datacircle.dev/find-email-apis/#{provider |> String.downcase() |> String.replace(" ", "-")}",
      "website" => "https://example.com",
      "use" => String.duplicate("Terms of use. ", 40),
      "strengths" => ["under $5 per 1,000"]
    }
  end

  def plans do
    [
      plan("Employee email", 1, "Emelia", "Growth", 76.6, 4.99),
      plan("Employee email", 2, "Bright Data", "Pay as you go", 70.1, 1.5),
      plan("Employee email", 3, "Emelia", "Starter", 60.2, 9.9),
      plan("Email validation", 1, "Bright Data", "Pay as you go", 61.0, 1.5)
    ]
  end

  def handle(%{method: "GET", path: "/v1/apis"}), do: ok(@apis)

  def handle(%{method: "GET", path: "/v1/apis/" <> rest, query: query} = request) do
    case api_of(String.replace_suffix(rest, "/best", "")) do
      %{"slug" => "email-finder"} -> best(query)
      _ -> not_found(request)
    end
  end

  def handle(%{method: "GET", path: "/v1/plans", query: query}) do
    api = Map.get(query, "api", "")
    words = query |> Map.get("query", "") |> String.downcase() |> String.split()
    found_api = if api != "", do: api_of(api)

    if api != "" and found_api == nil do
      {400, [{"content-type", "application/json"}],
       %{"error" => "api must be one of: #{Enum.map_join(@apis, ", ", & &1["api"])}, or a slug /apis gives"}}
    else
      found =
        for plan <- plans(),
            api == "" or plan["api"] == found_api["api"],
            name = String.downcase("#{plan["provider"]} #{plan["plan"]}"),
            Enum.all?(words, &String.contains?(name, &1)),
            do: plan

      found = if query["sort"] == "price", do: Enum.sort_by(found, & &1["perThousand"]), else: found
      offset = String.to_integer(Map.get(query, "offset", "0"))
      limit = String.to_integer(Map.get(query, "limit", "10"))
      ok(%{"total" => length(found), "offset" => offset, "plans" => found |> Enum.drop(offset) |> Enum.take(limit)})
    end
  end

  def handle(%{method: "GET", path: "/v1/providers/bright-data", query: query}), do: ok(bright_data(query["plans"]))

  def handle(%{method: "GET", path: "/v1/providers/" <> slug}) do
    {404, [{"content-type", "application/json"}],
     %{"error" => "no provider has the slug #{slug}: find one by name at /v1/plans?query=<its name>"}}
  end

  # An API as /v1 finds it: its slug or its name, in any case.
  defp api_of(value) do
    wanted = ReqLLMDatacircle.Logic.slugify(value)
    Enum.find(@apis, &(wanted in [&1["slug"], ReqLLMDatacircle.Logic.slugify(&1["api"])]))
  end

  defp best(query) do
    limit = String.to_integer(Map.get(query, "limit", "10"))
    best = Enum.filter(plans(), &(&1["api"] == "Employee email"))

    ok(%{
      "api" => "Employee email",
      "slug" => "email-finder",
      "total" => length(best),
      "sheetPage" => "https://datacircle.dev/email-finder-api-pricing",
      "bestPage" => "https://datacircle.dev/best-email-finder-api",
      "plans" => Enum.take(best, limit)
    })
  end

  defp not_found(%{path: "/v1/apis/" <> rest}) do
    slug = String.replace_suffix(rest, "/best", "")
    {404, [{"content-type", "application/json"}], %{"error" => "no API has the slug #{slug}"}}
  end

  # Bright Data's answer as its plans query asks: every plan (all, the default), each API's best alone, or none.
  defp bright_data(plans) do
    answer = %{
      "provider" => "Bright Data",
      "slug" => "bright-data",
      "website" => "https://brightdata.com",
      "apis" => [
        %{
          "api" => "Employee profile",
          "slug" => "linkedin-profile",
          "rank" => nil,
          "plans" => [%{"plan" => "Scale", "rank" => nil, "score" => nil, "perThousand" => 1.3}]
        },
        %{
          "api" => "Employee email",
          "slug" => "email-finder",
          "rank" => 2,
          "bestPage" => "https://datacircle.dev/best-email-finder-api",
          "plans" => [
            %{"plan" => "Scale", "rank" => 5, "score" => 50.0, "perThousand" => 1.3, "page" => "p5"},
            %{"plan" => "Pay as you go", "rank" => 2, "score" => 70.1, "perThousand" => 1.5, "page" => "p2"}
          ]
        },
        %{
          "api" => "Email validation",
          "slug" => "email-verification",
          "rank" => 1,
          "plans" => [%{"plan" => "Pay as you go", "rank" => 1, "score" => 61.0, "perThousand" => 1.5, "page" => "p1"}]
        }
      ]
    }

    apis =
      for %{"plans" => all} = api <- answer["apis"] do
        api = Map.put(api, "planCount", length(all))

        case plans do
          "none" -> Map.delete(api, "plans")
          "best" -> Map.put(api, "plans", [Enum.min_by(all, &(&1["rank"] || 1_000_000))])
          _ -> api
        end
      end

    %{answer | "apis" => apis}
  end

  defp ok(body), do: {200, [{"content-type", "application/json"}], body}
end
