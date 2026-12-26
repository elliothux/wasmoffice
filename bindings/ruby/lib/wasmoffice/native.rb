# frozen_string_literal: true

require "fiddle"
require_relative "version"
require_relative "errors"

module WasmOffice
  module Format
    INSPECT = 0
    DOCX = 1
    XLSX = 2
    PPTX = 3
    PDF = 4
    IMPORTER = 5
  end

  class Native
    SIZE_T = Fiddle::SIZEOF_SIZE_T == 8 ? Fiddle::TYPE_UINT64_T : Fiddle::TYPE_UINT32_T
    INT32 = Fiddle::TYPE_INT32_T
    VOIDP = Fiddle::TYPE_VOIDP
    VOID = Fiddle::TYPE_VOID
    PACK_PTR_LEN = Fiddle::SIZEOF_VOIDP == 8 ? "Q!Q!" : "L!L!"
    STRUCT_SIZE = Fiddle::SIZEOF_VOIDP + Fiddle::SIZEOF_SIZE_T

    attr_reader :abi_version, :sdk_version, :path

    def self.default_library_name
      case RUBY_PLATFORM
      when /darwin/i then "libwasmoffice_native.dylib"
      when /mswin|mingw|cygwin/i then "wasmoffice_native.dll"
      else "libwasmoffice_native.so"
      end
    end

    def self.resolve_path(explicit = nil)
      if explicit && !explicit.empty?
        raise Error.new("library", "library-missing", "Native library not found: #{explicit}") unless File.file?(explicit)

        return explicit
      end

      env_path = ENV["WASMOFFICE_NATIVE_LIB"]
      if env_path && !env_path.empty?
        raise Error.new("library", "library-missing", "WASMOFFICE_NATIVE_LIB not found: #{env_path}") unless File.file?(env_path)

        return env_path
      end

      lib_name = default_library_name
      bundled = File.expand_path(File.join("native", lib_name), __dir__)
      return bundled if File.file?(bundled)

      raise Error.new(
        "library",
        "library-missing",
        "Native library #{lib_name} not found in #{File.dirname(bundled)}; set WASMOFFICE_NATIVE_LIB or install a platform gem."
      )
    end

    def initialize(library_path = nil)
      @path = self.class.resolve_path(library_path)
      begin
        @handle = Fiddle.dlopen(@path)
      rescue Fiddle::DLError => e
        raise Error.new("library", "library-load-failed", "Failed to load #{@path}: #{e.message}")
      end

      @abi_version_fn = bind("wasmoffice_abi_version", [], INT32)
      @sdk_version_fn = bind("wasmoffice_sdk_version", [], VOIDP)
      @init_fn = bind("wasmoffice_init", [], INT32)
      @context_new_fn = bind("wasmoffice_context_new", [INT32, VOIDP], INT32)
      @context_close_fn = bind("wasmoffice_context_close", [VOIDP], INT32)
      @context_free_fn = bind("wasmoffice_context_free", [VOIDP], VOID)
      @context_is_closed_fn = bind("wasmoffice_context_is_closed", [VOIDP], INT32)
      @add_font_fn = bind("wasmoffice_add_font", [VOIDP, VOIDP, SIZE_T, VOIDP, SIZE_T, VOIDP], INT32)
      @call_fn = bind("wasmoffice_call", [VOIDP, VOIDP, SIZE_T, VOIDP, SIZE_T, VOIDP], INT32)
      @take_output_fn = bind("wasmoffice_take_output", [VOIDP, INT32, VOIDP, VOIDP], INT32)
      @last_error_fn = bind("wasmoffice_last_error", [VOIDP, VOIDP, VOIDP], INT32)
      @bytes_free_fn = bind("wasmoffice_bytes_free", [VOIDP], VOID)

      st = @init_fn.call
      raise Error.from_status(st, "wasmoffice_init failed") unless st == 0

      @abi_version = @abi_version_fn.call
      unless @abi_version == WasmOffice::ABI_VERSION
        raise Error.new(
          "library",
          "abi-mismatch",
          "ABI mismatch: expected #{WasmOffice::ABI_VERSION}, got #{@abi_version}"
        )
      end

      ver_ptr = @sdk_version_fn.call
      raise Error.new("library", "sdk-version-mismatch", "Native SDK version is null") if ver_ptr.null?

      @sdk_version = ver_ptr.to_s.force_encoding(Encoding::UTF_8)
      unless @sdk_version == WasmOffice::VERSION
        raise Error.new(
          "library",
          "sdk-version-mismatch",
          "SDK version mismatch: expected #{WasmOffice::VERSION}, got #{@sdk_version}"
        )
      end
    end

    def context_new(format)
      out_ctx = Fiddle::Pointer.malloc(Fiddle::SIZEOF_VOIDP, Fiddle::RUBY_FREE)
      out_ctx[0, Fiddle::SIZEOF_VOIDP] = "\0" * Fiddle::SIZEOF_VOIDP
      st = @context_new_fn.call(format, out_ctx)
      raise Error.from_status(st, "Failed to create context for format #{format}") unless st == 0

      raw = out_ctx[0, Fiddle::SIZEOF_VOIDP].unpack1(Fiddle::SIZEOF_VOIDP == 8 ? "Q!" : "L!")
      raise Error.new("internal", "null-context", "Returned null context") if raw == 0

      Fiddle::Pointer.new(raw)
    end

    def context_close(ctx)
      @context_close_fn.call(ctx)
    end

    def context_free(ctx)
      @context_free_fn.call(ctx)
    end

    def context_is_closed(ctx)
      @context_is_closed_fn.call(ctx) != 0
    end

    def last_error(ctx, fallback)
      out_ptr = Fiddle::Pointer.malloc(Fiddle::SIZEOF_VOIDP, Fiddle::RUBY_FREE)
      out_len = Fiddle::Pointer.malloc(Fiddle::SIZEOF_SIZE_T, Fiddle::RUBY_FREE)
      st = @last_error_fn.call(ctx, out_ptr, out_len)
      if st == 0
        raw_ptr = out_ptr[0, Fiddle::SIZEOF_VOIDP].unpack1(Fiddle::SIZEOF_VOIDP == 8 ? "Q!" : "L!")
        len = out_len[0, Fiddle::SIZEOF_SIZE_T].unpack1(Fiddle::SIZEOF_SIZE_T == 8 ? "Q!" : "L!")
        if raw_ptr != 0 && len > 0
          return Fiddle::Pointer.new(raw_ptr)[0, len].force_encoding(Encoding::UTF_8)
        end
      end
      fallback
    end

    def add_font(ctx, font_bytes, identity)
      font_bin = font_bytes.b
      id_bin = identity.encode(Encoding::UTF_8).b
      raise Error.new("invalid-arg", "invalid-arg", "Font identity must be non-empty") if id_bin.empty?
      if font_bin.bytesize > WasmOffice::INPUT_BYTE_BUDGET
        raise Error.new("budget", "limit-exceeded", "Font bytes exceed 256 MiB budget")
      end

      owned = alloc_owned_bytes
      font_ptr = font_bin.empty? ? Fiddle::NULL : Fiddle::Pointer[font_bin]
      id_ptr = Fiddle::Pointer[id_bin]
      st = @add_font_fn.call(ctx, font_ptr, font_bin.bytesize, id_ptr, id_bin.bytesize, owned)
      if st != 0
        msg = last_error(ctx, "wasmoffice_add_font failed")
        @bytes_free_fn.call(owned)
        raise Error.from_status(st, msg)
      end
      copy_and_free_owned(owned).force_encoding(Encoding::UTF_8)
    end

    def call_json(ctx, req_json, attachments = [])
      req_bin = req_json.encode(Encoding::UTF_8).b
      if req_bin.bytesize > WasmOffice::INPUT_BYTE_BUDGET
        raise Error.new("budget", "limit-exceeded", "Request JSON exceeds 256 MiB budget")
      end

      total = 0
      att_bins = attachments.map do |att|
        bin = att.b
        if bin.bytesize > WasmOffice::INPUT_BYTE_BUDGET - total
          raise Error.new("budget", "limit-exceeded", "Cumulative attachment bytes exceed 256 MiB budget")
        end
        total += bin.bytesize
        bin
      end

      kept_ptrs = []
      slice_buf = Fiddle::NULL
      unless att_bins.empty?
        raw_slices = att_bins.map do |bin|
          if bin.empty?
            [0, 0].pack(PACK_PTR_LEN)
          else
            p = Fiddle::Pointer[bin]
            kept_ptrs << p
            [p.to_i, bin.bytesize].pack(PACK_PTR_LEN)
          end
        end.join
        slice_buf = Fiddle::Pointer[raw_slices]
        kept_ptrs << slice_buf
      end

      req_ptr = req_bin.empty? ? Fiddle::NULL : Fiddle::Pointer[req_bin]
      owned = alloc_owned_bytes
      st = @call_fn.call(ctx, req_ptr, req_bin.bytesize, slice_buf, att_bins.length, owned)
      if st != 0
        msg = last_error(ctx, "wasmoffice_call failed")
        @bytes_free_fn.call(owned)
        raise Error.from_status(st, msg)
      end
      copy_and_free_owned(owned).force_encoding(Encoding::UTF_8)
    end

    def take_output(ctx, slot)
      raise Error.new("invalid-arg", "invalid-arg", "Negative output slot: #{slot}") if slot < 0

      owned = alloc_owned_bytes
      out_found = Fiddle::Pointer.malloc(4, Fiddle::RUBY_FREE)
      out_found[0, 4] = "\0\0\0\0"
      st = @take_output_fn.call(ctx, slot, owned, out_found)
      if st != 0
        msg = last_error(ctx, "wasmoffice_take_output failed")
        @bytes_free_fn.call(owned)
        raise Error.from_status(st, msg)
      end
      found = out_found[0, 4].unpack1("l")
      bytes = copy_and_free_owned(owned)
      found != 0 ? bytes : nil
    end

    private

    def bind(symbol, args, ret)
      Fiddle::Function.new(@handle[symbol], args, ret)
    end

    def alloc_owned_bytes
      buf = Fiddle::Pointer.malloc(STRUCT_SIZE, Fiddle::RUBY_FREE)
      buf[0, STRUCT_SIZE] = "\0" * STRUCT_SIZE
      buf
    end

    def copy_and_free_owned(owned)
      data_addr, len = owned[0, STRUCT_SIZE].unpack(PACK_PTR_LEN)
      return "".b if data_addr == 0 || len == 0

      Fiddle::Pointer.new(data_addr)[0, len].b
    ensure
      @bytes_free_fn.call(owned)
    end
  end
end
