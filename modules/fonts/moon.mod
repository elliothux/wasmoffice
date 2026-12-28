name = "wasmoffice/fonts"

version = "0.0.5"

license = "Apache-2.0"

repository = "https://github.com/elliothux/wasmoffice"

description = "Font identity, permissions, manifest validation, SFNT inspection, matching, registry, and Pull coordination for wasmoffice."

source = "src"

preferred_target = "wasm-gc"

import {
  "wasmoffice/core@0.0.5",
  "moonbitlang/x@0.5.9",
  "wasmoffice/harfbuzz@0.1.0",
  "Milky2018/moon_skrifa@0.2.0",
}
