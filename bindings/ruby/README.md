# wasmoffice (Ruby)

Zero-dependency Ruby bindings for the WasmOffice native C ABI (`libwasmoffice_native`, ABI 20) using Ruby's standard library `fiddle`.

## Usage

```ruby
require "wasmoffice"

engine = WasmOffice.load
engine.open_session(WasmOffice::Format::DOCX) do |session|
  budget = JSON.parse(session.call_json({ operation: "budget" }))["value"]
  session.call_json({ operation: "createDocx", budget: budget })
  session.call_json({ operation: "saveDocx" })
  docx_bytes = session.take_output(0)
end
```
