name = "wasmoffice/layout"

version = "0.0.6"

license = "Apache-2.0"

repository = "https://github.com/elliothux/wasmoffice"

description = "Deterministic text shaping, BiDi ordering, script inheritance, cursor affinity, and line breaking."

source = "src"

preferred_target = "wasm-gc"

import {
  "wasmoffice/core@0.0.6",
  "wasmoffice/fonts@0.0.6",
}
