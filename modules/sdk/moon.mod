name = "wasmoffice/sdk"

version = "0.0.6"

license = "Apache-2.0"

repository = "https://github.com/elliothux/wasmoffice"

description = "High-level MoonBit SDK facades for DOCX, XLSX, PPTX, and PDF in wasmoffice."

source = "src"

preferred_target = "wasm-gc"

import {
  "wasmoffice/core@0.0.6",
  "wasmoffice/layout@0.0.6",
  "wasmoffice/formats@0.0.6",
  "wasmoffice/protocol@0.0.6",
}
