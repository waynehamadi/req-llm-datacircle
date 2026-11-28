# The live calls of Datacircle's API run with DATACIRCLE_LIVE=1.
Logger.configure(level: :info)
ExUnit.start(exclude: if(System.get_env("DATACIRCLE_LIVE") == "1", do: [], else: [:live]))
