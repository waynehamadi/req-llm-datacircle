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

  def handle(%{method: "GET", path: "/v1/apis/email-finder/best", query: query}) do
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

  def handle(%{method: "GET", path: "/v1/apis/" <> rest}) do
    slug = String.replace_suffix(rest, "/best", "")
    {404, [{"content-type", "application/json"}], %{"error" => "no API has the slug #{slug}"}}
  end

  def handle(%{method: "GET", path: "/v1/plans", query: query}) do
    api = Map.get(query, "api", "")
    words = query |> Map.get("query", "") |> String.downcase() |> String.split()

    if api != "" and api not in Enum.flat_map(@apis, &[&1["api"], &1["slug"]]) do
      {400, [{"content-type", "application/json"}],
       %{"error" => "api must be one of: #{Enum.map_join(@apis, ", ", & &1["api"])}, or a slug /apis gives"}}
    else
      found =
        for plan <- plans(),
            api == "" or Enum.any?(@apis, &(&1["api"] == plan["api"] and api in [&1["api"], &1["slug"]])),
            name = String.downcase("#{plan["provider"]} #{plan["plan"]}"),
            Enum.all?(words, &String.contains?(name, &1)),
            do: plan

      found = if query["sort"] == "price", do: Enum.sort_by(found, & &1["perThousand"]), else: found
      offset = String.to_integer(Map.get(query, "offset", "0"))
      limit = String.to_integer(Map.get(query, "limit", "10"))
      ok(%{"total" => length(found), "offset" => offset, "plans" => found |> Enum.drop(offset) |> Enum.take(limit)})
    end
  end

  def handle(%{method: "GET", path: "/v1/providers/bright-data"}) do
    ok(%{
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
    })
  end

  def handle(%{method: "GET", path: "/v1/providers/" <> slug}) do
    {404, [{"content-type", "application/json"}],
     %{"error" => "no provider has the slug #{slug}: find one by name at /v1/plans?query=<its name>"}}
  end

  defp ok(body), do: {200, [{"content-type", "application/json"}], body}
end
