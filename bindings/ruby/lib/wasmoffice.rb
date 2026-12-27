# frozen_string_literal: true

require_relative "wasmoffice/version"
require_relative "wasmoffice/errors"
require_relative "wasmoffice/native"
require_relative "wasmoffice/session"

module WasmOffice
  def self.load(library_path = nil)
    Engine.new(library_path)
  end
end
