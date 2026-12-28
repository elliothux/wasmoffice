name = "wasmoffice/formats"

version = "0.0.5"

license = "Apache-2.0"

repository = "https://github.com/elliothux/wasmoffice"

description = "Document format engines for DOCX, XLSX, PPTX, and PDF in wasmoffice."

source = "src"

preferred_target = "wasm-gc"

import {
  "wasmoffice/core@0.0.5",
  "wasmoffice/fonts@0.0.5",
  "wasmoffice/pdflite@0.3.8",
  "wasmoffice/image@0.2.1",
  "wasmoffice/layout@0.0.5",
  "moonbit-community/flate@0.8.5",
  "moonbitlang/x@0.5.9",
  "moonbit-community/ucd@0.5.2",
  "moonbit-community/cmark@0.4.12",
  "moonbit-community/html@0.2.1",
  "moonbitlang/quickcheck@0.15.2",
}
