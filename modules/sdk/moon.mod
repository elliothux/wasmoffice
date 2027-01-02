name = "wasmoffice/sdk"

version = "0.0.6"

license = "Apache-2.0"

repository = "https://github.com/elliothux/wasmoffice"

description = "Minimal Day-One SDK contracts and single-format memory entry points for wasmoffice."

source = "src"

preferred_target = "wasm-gc"

import {
  "wasmoffice/core@0.0.6",
  "wasmoffice/document@0.0.6",
  "wasmoffice/fonts@0.0.6",
  "wasmoffice/layout@0.0.6",
  "wasmoffice/ooxml@0.0.6",
  "wasmoffice/pdf@0.0.6",
  "wasmoffice/presentation@0.0.6",
  "wasmoffice/spreadsheet@0.0.6",
}
