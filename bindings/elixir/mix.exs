defmodule WasmOffice.MixProject do
  use Mix.Project

  @version "0.0.5"
  @source_url "https://github.com/elliothux/wasmoffice"

  def project do
    [
      app: :wasmoffice,
      version: @version,
      elixir: "~> 1.16",
      start_permanent: Mix.env() == :prod,
      compilers: [:elixir_make] ++ Mix.compilers(),
      make_makefile: make_makefile(),
      make_env: fn -> %{"WASMOFFICE_VERSION" => @version} end,
      deps: deps(),
      description: description(),
      package: package(),
      source_url: @source_url,
      homepage_url: "https://wasmoffice.dev"
    ]
  end

  def application do
    [
      extra_applications: [:logger, :inets, :ssl, :crypto]
    ]
  end

  defp make_makefile do
    case :os.type() do
      {:win32, _} -> "Makefile.win"
      _ -> "Makefile"
    end
  end

  defp deps do
    [
      {:elixir_make, "~> 0.9", runtime: false},
      {:jason, "~> 1.4"}
    ]
  end

  defp description do
    "Elixir dirty-CPU NIF bindings for the WasmOffice native C ABI (ABI 20)."
  end

  defp package do
    [
      name: "wasmoffice",
      licenses: ["Apache-2.0"],
      files: ~w(lib c_src scripts Makefile Makefile.win checksums.txt mix.exs README.md LICENSE),
      links: %{
        "GitHub" => "#{@source_url}/tree/release/bindings/elixir",
        "Website" => "https://wasmoffice.dev"
      }
    ]
  end
end
