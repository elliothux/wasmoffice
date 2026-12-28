name = "wasmoffice/bridge"

version = "0.0.5"

license = "Apache-2.0"

repository = "https://github.com/elliothux/wasmoffice"

description = "Command-bridge dispatch layer for DOCX, XLSX, PPTX, PDF, and format inspection in wasmoffice."

source = "src"

preferred_target = "wasm-gc"

import {
  "wasmoffice/core@0.0.5",
  "wasmoffice/fonts@0.0.5",
  "wasmoffice/formats@0.0.5",
  "wasmoffice/layout@0.0.5",
  "wasmoffice/protocol@0.0.5",
  "wasmoffice/sdk@0.0.5",
}
