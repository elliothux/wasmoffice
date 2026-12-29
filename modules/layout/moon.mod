name = "wasmoffice/layout"

version = "0.0.6"

license = "Apache-2.0"

repository = "https://github.com/elliothux/wasmoffice"

description = "Font shaping, BiDi, glyph outlines, and pagination layout engine for wasmoffice."

source = "src"

preferred_target = "wasm-gc"

import {
  "wasmoffice/core@0.0.6",
  "wasmoffice/fonts@0.0.6",
  "wasmoffice/harfbuzz@0.1.0",
  "moonbit-community/bidi@0.5.2",
  "Milky2018/moon_cosmic@0.3.10",
  "Milky2018/moon_skrifa@0.2.0",
  "Milky2018/moon_zeno@0.1.6",
  "moonbitlang/x@0.5.9",
  "moonbit-community/ucd@0.5.2",
  "moonbit-community/casefold@0.1.7",
}
