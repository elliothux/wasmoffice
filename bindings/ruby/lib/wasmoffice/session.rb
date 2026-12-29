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

    def self.pending_envelope?(response_json)
      parsed = response_json.is_a?(String) ? JSON.parse(response_json) : response_json
      parsed.is_a?(Hash) && parsed["ok"] == false && parsed["pending"].is_a?(Hash)
    rescue JSON::ParserError
      false
    end

    def set_font_catalog(source_key:, kind:, manifest_json:, trust: nil)
      payload = {
        operation: "setFontCatalog",
        sourceKey: source_key,
        kind: kind,
        manifestJson: manifest_json
      }
      payload[:trust] = trust unless trust.nil? || trust.empty?
      call_json(payload)
    end

    def set_font_policy(policy = {})
      call_json(policy.merge(operation: "setFontPolicy"))
    end

    def get_font_snapshot
      call_json({ operation: "getFontSnapshot" })
    end

    def supply_font_resource(operation_id:, request_id:, status:, bytes: nil, reason: nil)
      payload = {
        operation: "supplyFontResource",
        operationId: operation_id,
        requestId: request_id,
        status: status
      }
      attachments = []
      unless bytes.nil?
        payload[:bytes] = 0
        attachments << bytes
      end
      payload[:reason] = reason unless reason.nil? || reason.empty?
      call_json(payload, attachments)
    end

    def resume_font_operation(operation_id)
      call_json({ operation: "resumeFontOperation", operationId: operation_id })
    end

    def cancel_font_operation(operation_id)
      call_json({ operation: "cancelFontOperation", operationId: operation_id })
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
