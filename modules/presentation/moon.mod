name = "wasmoffice/presentation"

version = "0.0.6"

license = "Apache-2.0"

repository = "https://github.com/elliothux/wasmoffice"

description = "PPTX presentation domain model, transaction edits, and surgical OOXML codec."

source = "src"

preferred_target = "wasm-gc"

import {
  "wasmoffice/core@0.0.6",
  "wasmoffice/ooxml@0.0.6",
}
