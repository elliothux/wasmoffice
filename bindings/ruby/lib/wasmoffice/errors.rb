# frozen_string_literal: true

module WasmOffice
  class Error < StandardError
    attr_reader :kind, :code

    def initialize(kind, code, message)
      @kind = kind
      @code = code
      super("[#{kind}:#{code}] #{message}")
    end

    def self.from_status(status, message)
      case status
      when 1 then new("invalid-arg", "invalid-arg", message)
      when 2 then new("invalid-utf8", "invalid-utf8", message)
      when 3 then new("budget", "limit-exceeded", message)
      when 4 then new("closed", "closed-session", message)
      when 5 then new("not-found", "not-found", message)
      when 7 then new("library", "not-initialized", message)
      else new("internal", "internal", message)
      end
    end
  end
end
