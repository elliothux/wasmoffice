# frozen_string_literal: true

require "json"
require_relative "native"

module WasmOffice
  class Engine
    def initialize(library_path = nil)
      @native = Native.new(library_path)
    end

    def abi_version
      @native.abi_version
    end

    def sdk_version
      @native.sdk_version
    end

    def open_session(format)
      session = Session.new(@native, format)
      if block_given?
        begin
          return yield session
        ensure
          session.close
        end
      end
      session
    end
  end

  class Session
    attr_reader :format

    def initialize(native, format)
      @native = native
      @format = format
      @mutex = Mutex.new
      @ctx = native.context_new(format)
    end

    def closed?
      @mutex.synchronize do
        @ctx.nil? || @native.context_is_closed(@ctx)
      end
    end

    def add_font(font_bytes, identity)
      @mutex.synchronize do
        @native.add_font(require_open_locked, font_bytes, identity)
      end
    end

    def call_json(request_json, attachments = [])
      payload = request_json.is_a?(String) ? request_json : JSON.generate(request_json)
      @mutex.synchronize do
        @native.call_json(require_open_locked, payload, attachments)
      end
    end

    def take_output(slot)
      @mutex.synchronize do
        @native.take_output(require_open_locked, slot)
      end
    end

    def close
      @mutex.synchronize do
        return if @ctx.nil?

        handle = @ctx
        @ctx = nil
        @native.context_close(handle)
        @native.context_free(handle)
      end
    end

    private

    def require_open_locked
      raise Error.new("closed", "closed-session", "Session is closed") if @ctx.nil? || @native.context_is_closed(@ctx)

      @ctx
    end
  end
end
