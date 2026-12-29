# Downloads and SHA-256 verifies libwasmoffice_native for the current host into priv/.
version = System.get_env("WASMOFFICE_VERSION") || "0.0.6"
priv_dir = Path.expand(List.first(System.argv()) || "priv")
File.mkdir_p!(priv_dir)

local_override = System.get_env("WASMOFFICE_NATIVE_LIB")

if local_override && local_override != "" do
  unless File.regular?(local_override) do
    Mix.raise("WASMOFFICE_NATIVE_LIB does not exist: #{local_override}")
  end

  dest = Path.join(priv_dir, Path.basename(local_override))
  File.cp!(local_override, dest)
  IO.puts("Copied local native library to #{dest}")
  System.halt(0)
end

{os_family, os_name} = :os.type()
arch_str = to_string(:erlang.system_info(:system_architecture))

{platform, ext, lib_name} =
  case {os_family, os_name, arch_str} do
    {:unix, :linux, a} ->
      if String.contains?(a, "aarch64") or String.contains?(a, "arm64") do
        {"linux-arm64", "tar.gz", "libwasmoffice_native.so"}
      else
        {"linux-x64", "tar.gz", "libwasmoffice_native.so"}
      end

    {:unix, :darwin, _} ->
      {"darwin-arm64", "tar.gz", "libwasmoffice_native.dylib"}

    {:win32, _, _} ->
      {"windows-x64", "zip", "wasmoffice_native.dll"}

    other ->
      Mix.raise("Unsupported platform for WasmOffice prebuilt library: #{inspect(other)}")
  end

dest = Path.join(priv_dir, lib_name)
if File.regular?(dest), do: System.halt(0)

archive_name = "wasmoffice-native-#{platform}.#{ext}"
checksums_path = Path.expand("checksums.txt")

expected_sha =
  System.get_env("WASMOFFICE_NATIVE_SHA256") ||
    (if File.regular?(checksums_path) do
       checksums_path
       |> File.read!()
       |> String.split("\n", trim: true)
       |> Enum.find_value(fn line ->
         trimmed = String.trim(line)
         if String.starts_with?(trimmed, "#") do
           nil
         else
           case String.split(trimmed) do
             [hash, name] when byte_size(hash) == 64 ->
               if String.trim_leading(name, "*") == archive_name, do: String.downcase(hash)

             _ ->
               nil
           end
         end
       end)
     end)

unless expected_sha do
  Mix.raise(
    "Missing SHA-256 checksum for #{archive_name}. Set WASMOFFICE_NATIVE_LIB for local/offline builds."
  )
end

url =
  System.get_env("WASMOFFICE_NATIVE_URL") ||
    "https://github.com/elliothux/wasmoffice/releases/download/v#{version}/#{archive_name}"

tmp_dir = Path.join(System.tmp_dir!(), "wasmoffice-ex-#{:erlang.unique_integer([:positive])}")
File.mkdir_p!(tmp_dir)
archive_path = Path.join(tmp_dir, archive_name)

try do
  {_, 0} = System.cmd("curl", ["-fsSL", "--retry", "3", "-o", archive_path, url], into: IO.stream(:stdio, :line))
  actual_sha =
    archive_path
    |> File.read!()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)

  if actual_sha != String.downcase(expected_sha) do
    Mix.raise("SHA-256 mismatch for #{archive_name}: expected #{expected_sha}, got #{actual_sha}")
  end

  unpack_dir = Path.join(tmp_dir, "unpacked")
  File.mkdir_p!(unpack_dir)

  if ext == "zip" and os_family == :win32 do
    ps =
      "Expand-Archive -LiteralPath '#{String.replace(archive_path, "'", "''")}' " <>
        "-DestinationPath '#{String.replace(unpack_dir, "'", "''")}' -Force"

    {_, 0} = System.cmd("powershell", ["-NoProfile", "-NonInteractive", "-Command", ps])
  else
    {_, 0} = System.cmd("tar", ["-xzf", archive_path, "-C", unpack_dir])
  end

  found =
    Path.wildcard(Path.join(unpack_dir, "**/#{lib_name}"))
    |> List.first()

  unless found do
    Mix.raise("Archive #{archive_name} did not contain #{lib_name}")
  end

  File.cp!(found, dest)
  IO.puts("Installed verified #{dest}")
after
  File.rm_rf(tmp_dir)
end
