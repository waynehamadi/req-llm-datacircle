defmodule ReqLLMDatacircle.TestServer do
  @moduledoc false
  # An HTTP server on 127.0.0.1 for the tests: each request is given to `handler`, a function of the request
  # (`%{method, path, query, headers, body}`) to `{status, headers, body}` or `{:sleep, ms, response}`, and sent to
  # the test's process as `{:request, request}`. One connection a request, closed after its answer.

  def start(handler) do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, packet: :raw, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listen)
    owner = self()
    pid = spawn_link(fn -> accept(listen, handler, owner) end)
    :ok = :gen_tcp.controlling_process(listen, pid)
    %{url: "http://127.0.0.1:#{port}", pid: pid}
  end

  # The address of a port nothing listens on.
  def closed_url do
    {:ok, listen} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(listen)
    :gen_tcp.close(listen)
    "http://127.0.0.1:#{port}"
  end

  defp accept(listen, handler, owner) do
    {:ok, socket} = :gen_tcp.accept(listen)
    pid = spawn(fn -> serve(socket, handler, owner) end)
    :gen_tcp.controlling_process(socket, pid)
    accept(listen, handler, owner)
  end

  defp serve(socket, handler, owner) do
    with {:ok, head, rest} <- read_head(socket, ""),
         [line | header_lines] = String.split(head, "\r\n"),
         [method, target, _version] <- String.split(line, " ", parts: 3) do
      headers =
        for header <- header_lines,
            [key, value] = String.split(header, ":", parts: 2),
            do: {String.downcase(key), String.trim(value)}

      length = headers |> List.keyfind("content-length", 0, {nil, "0"}) |> elem(1) |> String.to_integer()
      body = read_body(socket, rest, length)
      uri = URI.parse(target)
      query = URI.decode_query(uri.query || "")
      request = %{method: method, path: uri.path, query: query, headers: Map.new(headers), body: body}
      send(owner, {:request, request})
      respond(socket, handler.(request))
    end

    :gen_tcp.close(socket)
  end

  defp respond(socket, {:sleep, ms, response}) do
    Process.sleep(ms)
    respond(socket, response)
  end

  defp respond(socket, {status, headers, body}) do
    body = if is_binary(body), do: body, else: Jason.encode!(body)
    headers = [{"content-length", byte_size(body)}, {"connection", "close"} | headers]
    head = Enum.map_join(headers, "", fn {key, value} -> "#{key}: #{value}\r\n" end)
    :gen_tcp.send(socket, "HTTP/1.1 #{status} #{reason(status)}\r\n#{head}\r\n#{body}")
  end

  defp read_head(socket, buffer) do
    case :binary.split(buffer, "\r\n\r\n") do
      [head, rest] ->
        {:ok, head, rest}

      [_] ->
        case :gen_tcp.recv(socket, 0, 5_000) do
          {:ok, data} -> read_head(socket, buffer <> data)
          error -> error
        end
    end
  end

  defp read_body(_socket, buffer, length) when byte_size(buffer) >= length, do: buffer

  defp read_body(socket, buffer, length) do
    {:ok, data} = :gen_tcp.recv(socket, 0, 5_000)
    read_body(socket, buffer <> data, length)
  end

  defp reason(200), do: "OK"
  defp reason(400), do: "Bad Request"
  defp reason(404), do: "Not Found"
  defp reason(429), do: "Too Many Requests"
  defp reason(502), do: "Bad Gateway"
  defp reason(_), do: "Status"
end
