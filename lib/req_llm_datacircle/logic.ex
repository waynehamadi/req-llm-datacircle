defmodule ReqLLMDatacircle.Logic do
  @moduledoc false
  # What each tool does with the API's answers: the keys a model needs of a plan, and words that tell it what to send
  # when it sent a provider where an API goes, or a slug where a name does.

  alias ReqLLMDatacircle.{Client, Error}

  # A plan holds about 90 keys (its terms of use, its aggregators...); these choose a plan, the rest is on its page:
  # 10 plans of these keys take about 2,500 bytes of a model's context.
  @plan_keys ~w(api rank provider plan score perThousand notFoundPerThousand billing pay currency page)

  # Where a provider's plans are, for a model that sent a provider's name to an API's tool.
  @for_provider "A provider's plans: datacircle_search_plans with its name as query, like bright data, or datacircle_provider."

  def list_apis(client, args) do
    with {:ok, query} <- text(args, "query"),
         {:ok, limit} <- count(args, "limit"),
         {:ok, answer} <- Client.get(client, "/apis") do
      query = String.trim(query || "")
      words = query |> String.downcase() |> String.replace("-", " ") |> String.split()

      found =
        for api <- items(answer),
            name = String.downcase("#{api["api"]} #{String.replace(to_string(api["slug"]), "-", " ")}"),
            matched = Enum.count(words, &String.contains?(name, &1)),
            matched > 0 or words == [] do
          {matched, brief(api, ~w(api slug plans providers best bestPage))}
        end
        # The most words matched first, the sheet's order within each.
        |> Enum.sort_by(fn {matched, _} -> -matched end)

      out = %{
        "total" => length(found),
        "apis" => found |> Enum.take(clamp(limit, 10, 1, 200)) |> Enum.map(&elem(&1, 1))
      }

      case found do
        _ when words == [] ->
          {:ok, out}

        [{matched, _} | _] when matched == length(words) ->
          {:ok, out}

        _ ->
          # A provider's name sent as an API's, like Bright Data, whose data matches many APIs: where its plans are.
          {:ok,
           Map.put(
             out,
             "note",
             "No API's name holds every word of #{inspect(query)}. A provider's plans: datacircle_search_plans with its name as query, or datacircle_provider."
           )}
      end
    end
  end

  def best_plans(client, args) do
    with {:ok, slug} <- text(args, "slug"),
         {:ok, limit} <- count(args, "limit"),
         slug = slugify(slug || ""),
         :ok <-
           given(slug, "Give an API's slug, like email-finder: datacircle_list_apis gives every slug. #{@for_provider}") do
      params = if limit && limit > 0, do: [{"limit", to_string(min(limit, 50))}], else: []

      case Client.get(client, "/apis/#{slug}/best", params) do
        {:error, %Error{reason: :api, status: 404, message: message}} ->
          # A provider's name sent as the API's slug, like bright data: said so when it is one, else the API's words
          # and where a provider's plans are (qwen2.5:3b sent bright data here again and again on the words alone).
          message =
            case Client.get(client, "/providers/#{slug}") do
              {:ok, %{} = found} ->
                "#{name_of(found["provider"], slug)} is a provider, not an API: datacircle_provider with slug #{slug} gives the APIs it sells, datacircle_search_plans with its name as query its plans"

              _ ->
                "#{message}. datacircle_list_apis gives every API's slug. #{@for_provider}"
            end

          {:error, Error.new(:api, message, 404)}

        other ->
          with {:ok, answer} <- object(other), do: {:ok, Map.update(answer, "plans", [], &brief_plans/1)}
      end
    end
  end

  def search_plans(client, args) do
    with {:ok, api} <- text(args, "api"),
         {:ok, query} <- text(args, "query"),
         {:ok, sort} <- text(args, "sort"),
         {:ok, limit} <- count(args, "limit"),
         {:ok, offset} <- count(args, "offset") do
      search = fn api, query -> search(client, api, query, String.trim(sort || ""), limit, offset) end
      api = String.trim(api || "")
      query = String.trim(query || "")

      first = search.(api, query)

      {api, answer} =
        with {:error, %Error{status: 400, message: "api must be" <> _}} <- first,
             {:ok, slug} <- api_slug(client, api) do
          # An API's name or slug in another case, like Email-finder or employee email, which the API takes only as
          # /apis writes it: its slug.
          {slug, search.(slug, query)}
        else
          _ -> {api, first}
        end

      with {:ok, answer, api, query, note} <- not_an_api(answer, api, query, search),
           {:ok, answer} <- object({:ok, answer}) do
        {answer, note} = hyphens(answer, query, note, &search.(api, &1))
        answer = Map.update(answer, "plans", [], &brief_plans/1)
        {:ok, if(note == "", do: answer, else: Map.put(answer, "note", note))}
      end
    end
  end

  # A provider's name sent as the API: the plans whose provider or plan name holds it. With words of its own in query,
  # where every API is instead, as the API's answer names all of them.
  defp not_an_api({:error, %Error{status: 400, message: "api must be" <> _}}, api, query, search) do
    if query != "" do
      {:error,
       Error.new(:api, "No API is named #{inspect(api)}. datacircle_list_apis gives every API's name and slug.", 400)}
    else
      with {:ok, answer} <- search.("", api) do
        {:ok, answer, "", api,
         "No API is named #{inspect(api)}: these are the plans whose provider or plan name holds it."}
      end
    end
  end

  defp not_an_api({:ok, answer}, api, query, _search), do: {:ok, answer, api, query, ""}
  defp not_an_api(error, _api, _query, _search), do: error

  # A slug sent as a name, like bright-data, which no name holds: its words, like bright data. A name with a hyphen,
  # like A-Leads, is found as it is first.
  defp hyphens(%{"total" => total} = answer, query, note, search) when total == 0 do
    words = query |> String.replace("-", " ") |> String.split() |> Enum.join(" ")

    with true <- String.contains?(query, "-"),
         {:ok, %{} = again} <- search.(words) do
      {again,
       String.trim(
         "#{note} No provider's or plan's name holds #{inspect(query)}: these are the plans whose name holds #{inspect(words)}."
       )}
    else
      _ -> {answer, note}
    end
  end

  defp hyphens(answer, _query, note, _search), do: {answer, note}

  # The slug of the API whose name or slug is `api` in any case, as /apis gives it, if it is another way of writing it.
  defp api_slug(client, api) do
    wanted = slugify(api)

    with {:ok, answer} <- Client.get(client, "/apis"),
         %{"slug" => slug} when is_binary(slug) and slug != "" and slug != api <-
           Enum.find(
             items(answer),
             &(slugify(to_string(&1["slug"])) == wanted or slugify(to_string(&1["api"])) == wanted)
           ) do
      {:ok, slug}
    else
      _ -> :none
    end
  end

  defp search(client, api, query, sort, limit, offset) do
    params =
      [
        {"api", if(api != "", do: api)},
        {"query", if(query != "", do: query)},
        {"sort", if(sort in ~w(score provider price), do: sort)},
        {"limit", if(limit && limit > 0, do: to_string(min(limit, 50)))},
        {"offset", if(offset && offset > 0, do: to_string(offset))}
      ]
      |> Enum.reject(fn {_, value} -> is_nil(value) end)

    Client.get(client, "/plans", params)
  end

  def provider(client, args) do
    with {:ok, slug} <- text(args, "slug"),
         {:ok, limit} <- count(args, "limit"),
         slug = slugify(slug || ""),
         :ok <- given(slug, "Give a provider's slug or name, like bright-data or Bright Data"),
         {:ok, answer} <- provider_answer(client, slug) do
      apis =
        answer
        |> Map.get("apis")
        |> items()
        |> Enum.map(fn entry ->
          plans = items(entry["plans"])
          kept = entry |> brief(~w(api slug rank bestPage)) |> Map.put("plans", length(plans))

          case best_plan(plans) do
            nil -> kept
            best -> Map.put(kept, "best", brief(best, ~w(plan score perThousand page)))
          end
        end)
        # Its best rank first, the APIs where it has none last, in the API's order.
        |> Enum.with_index()
        |> Enum.sort_by(fn {api, index} ->
          if is_number(api["rank"]), do: {0, api["rank"], index}, else: {1, 0, index}
        end)
        |> Enum.map(&elem(&1, 0))

      ranked = Enum.count(apis, &is_number(&1["rank"]))
      best_rank = apis |> List.first(%{}) |> Map.get("rank")
      best_at = for api <- apis, is_number(best_rank) and api["rank"] == best_rank, do: api["api"]

      # The counts in words, first of the answer's keys: gpt-oss:120b read total, after 63 APIs, as where it is ranked.
      about =
        "#{name_of(answer["provider"], slug)} has plans on #{length(apis)} APIs on Datacircle and a rank on #{ranked} of them (1 is the best)." <>
          if(ranked > 0, do: " Its best rank: #{best_rank}, on #{Enum.join(best_at, ", ")}.", else: "")

      {:ok,
       Map.merge(answer, %{
         "about" => about,
         "total" => length(apis),
         "ranked" => ranked,
         "apis" => Enum.take(apis, clamp(limit, 10, 1, 200))
       })}
    end
  end

  defp provider_answer(client, slug) do
    case Client.get(client, "/providers/#{slug}") do
      {:error, %Error{reason: :api, status: 404, message: message}} ->
        # The API's words name its own address: the tool that finds a provider's name instead.
        {:error,
         Error.new(
           :api,
           "#{message}. datacircle_search_plans with words of its name as query gives each plan's provider.",
           404
         )}

      other ->
        object(other)
    end
  end

  # A provider's best plan on an API: its lowest rank, else its first.
  defp best_plan([]), do: nil

  defp best_plan(plans) do
    case Enum.filter(plans, &is_number(&1["rank"])) do
      [] -> hd(plans)
      ranked -> Enum.min_by(ranked, & &1["rank"])
    end
  end

  @doc false
  # The API's rule for a slug: the name in lowercase letters and digits, the rest a hyphen.
  def slugify(name) do
    name
    |> String.trim()
    |> String.downcase()
    |> :unicode.characters_to_nfkd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.split(~r/[^a-z0-9]+/, trim: true)
    |> Enum.join("-")
  end

  defp given("", advice), do: {:error, Error.new(:advice, advice)}
  defp given(_, _advice), do: :ok

  # Text a model may send as a number too, or as null: left out.
  defp text(args, key) do
    case Map.get(args, key) do
      nil -> {:ok, nil}
      value when is_binary(value) -> {:ok, value}
      value when is_number(value) -> {:ok, to_string(value)}
      _ -> {:error, Error.new(:advice, "#{key} must be text")}
    end
  end

  # A whole number a model may send as a number, as text ("3") or as null: left out.
  defp count(args, key) do
    case Map.get(args, key) do
      nil ->
        {:ok, nil}

      value when is_integer(value) ->
        {:ok, value}

      value when is_float(value) ->
        {:ok, trunc(value)}

      value when is_binary(value) ->
        # Text that is no number is left out, as an empty one is.
        case Float.parse(String.trim(value)) do
          {number, ""} -> {:ok, trunc(number)}
          _ -> {:ok, nil}
        end

      _ ->
        {:error, Error.new(:advice, "#{key} must be a whole number")}
    end
  end

  # An answer the tool adds keys to: a JSON object, as the spec gives every answer but /apis'.
  defp object({:ok, %{} = answer}), do: {:ok, answer}
  defp object({:ok, _}), do: {:error, Error.new(:decode, "Datacircle's API answered no JSON object")}
  defp object(error), do: error

  defp clamp(value, _default, low, high) when is_integer(value) and value > 0, do: value |> max(low) |> min(high)
  defp clamp(_value, default, _low, _high), do: default

  defp items(list) when is_list(list), do: Enum.filter(list, &is_map/1)
  defp items(_), do: []

  defp name_of(name, _slug) when is_binary(name) and name != "", do: name
  defp name_of(_name, slug), do: slug

  defp brief_plans(plans), do: plans |> items() |> Enum.map(&brief(&1, @plan_keys))

  # The keys of an item that hold a value.
  defp brief(item, keys), do: for({key, value} <- Map.take(item, keys), not is_nil(value), into: %{}, do: {key, value})
end
