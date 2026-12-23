name = "wasmoffice/core"

version = "0.0.2"

license = "Apache-2.0"

repository = "https://github.com/elliothux/wasmoffice"

description = "Core bounded archive, XML, OPC, text, failure, and format-probe primitives for wasmoffice."

source = "src"

preferred_target = "wasm-gc"

import {
  "moonbit-community/flate@0.8.5",
  "Milky2018/xml@0.5.0",
}
