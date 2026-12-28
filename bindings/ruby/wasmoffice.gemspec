# frozen_string_literal: true

require_relative "lib/wasmoffice/version"

Gem::Specification.new do |spec|
  spec.name = "wasmoffice"
  spec.version = WasmOffice::VERSION
  spec.authors = ["WasmOffice contributors"]
  spec.summary = "Zero-dependency Ruby Fiddle bindings for the WasmOffice native C ABI (ABI 20)."
  spec.description = "Inspect, edit, convert, and extract DOCX, XLSX, PPTX, and PDF documents using libwasmoffice_native via Ruby's standard library Fiddle."
  spec.homepage = "https://wasmoffice.dev"
  spec.license = "Apache-2.0"
  spec.required_ruby_version = ">= 3.1"

  spec.metadata = {
    "source_code_uri" => "https://github.com/elliothux/wasmoffice/tree/release/bindings/ruby",
    "bug_tracker_uri" => "https://github.com/elliothux/wasmoffice/issues",
    "homepage_uri" => "https://wasmoffice.dev"
  }

  base_files = Dir["lib/**/*.rb"] + ["README.md", "LICENSE", "NOTICE"]
  gem_platform = ENV["WASMOFFICE_GEM_PLATFORM"]
  if gem_platform && !gem_platform.empty?
    spec.platform = Gem::Platform.new(gem_platform)
    native_files = Dir["lib/wasmoffice/native/*"]
    raise "WASMOFFICE_GEM_PLATFORM=#{gem_platform} requires native library under lib/wasmoffice/native/" if native_files.empty?

    spec.files = base_files + native_files
  else
    spec.files = base_files
  end
  spec.require_paths = ["lib"]
end
