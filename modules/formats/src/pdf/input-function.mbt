///|
priv struct PdfInputFunction {
  domain : Array[Double]
  range : Array[Double]
  outputs : Int32
  evaluate : PdfFunctionEvaluation
}

///|
type PdfFunctionEvaluation = (Array[Double]) -> Array[Double] raise

///|
fn PdfInputFunction::eval(
  self : PdfInputFunction,
  values : Array[Double],
) -> Array[Double] raise {
  @pdfcore.sdk_check(1)
  guard values.length() * 2 == self.domain.length() else {
    @failure.reject(
      "invalid-pdf", "PDF function input arity does not match Domain",
    )
  }
  let input = values.mapi((i, value) => {
    value.max(self.domain[i * 2]).min(self.domain[i * 2 + 1])
  })
  let output = (self.evaluate)(input)
  guard output.length() == self.outputs &&
    output.all(value => !value.is_nan() && !value.is_inf()) else {
    @failure.reject("invalid-pdf", "Invalid PDF function output")
  }
  if self.range.is_empty() {
    output
  } else {
    output.mapi((i, value) => {
      value.max(self.range[i * 2]).min(self.range[i * 2 + 1])
    })
  }
}

///|
fn pdf_function_numbers(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  key : String,
  count : Int32,
  fallback~ : Array[Double]? = None,
) -> Array[Double] raise {
  let value = get(document, object, key)
  if value == @syntax.PdfNull && fallback is Some(values) {
    return values
  }
  guard value is PdfArray(values) && values.length() == count else {
    @failure.reject("invalid-pdf", "Invalid PDF function /" + key)
  }
  values.map(value => number(resolve(document, value)))
}

///|
fn pdf_function_pairs(values : Array[Double], strict : Bool) -> Bool {
  for index in 0..<(values.length() / 2) {
    if values[index * 2] > values[index * 2 + 1] ||
      (strict && values[index * 2] == values[index * 2 + 1]) {
      return false
    }
  }
  true
}

///|
fn pdf_input_function(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  inputs : Int32,
  outputs : Int32,
  depth~ : Int32 = 0,
) -> PdfInputFunction raise {
  guard inputs >= 1 && inputs <= 8 && outputs >= 1 && outputs <= 8 && depth < 8 else {
    @failure.reject("limit-exceeded", "PDF function dimensions exceed budget")
  }
  @pdfcore.sdk_check(1)
  let object = resolve(document, object)
  let domain = pdf_function_numbers(document, object, "Domain", inputs * 2)
  let range = pdf_function_numbers(
    document,
    object,
    "Range",
    outputs * 2,
    fallback=Some([]),
  )
  guard pdf_function_pairs(domain, true) && pdf_function_pairs(range, false) else {
    @failure.reject("invalid-pdf", "Unordered PDF function Domain or Range")
  }
  let kind = integer(get(document, object, "FunctionType"))
  let evaluate : PdfFunctionEvaluation = match kind {
    0 => pdf_sampled_function(document, object, domain, range, outputs)
    2 if inputs == 1 => {
      let first = pdf_function_numbers(
        document,
        object,
        "C0",
        outputs,
        fallback=Some([0]),
      )
      let last = pdf_function_numbers(
        document,
        object,
        "C1",
        outputs,
        fallback=Some([1]),
      )
      let exponent = number(get(document, object, "N"))
      guard first.length() == outputs && last.length() == outputs else {
        @failure.reject(
          "invalid-pdf", "PDF exponential function output arity differs",
        )
      }
      input => {
        let t = @math.pow(input[0], exponent)
        first.mapi((i, start) => start + t * (last[i] - start))
      }
    }
    3 if inputs == 1 => {
      guard get(document, object, "Functions") is PdfArray(children) &&
        !children.is_empty() &&
        children.length() <= 32 else {
        @failure.reject("invalid-pdf", "Invalid PDF stitching functions")
      }
      let size = children.length()
      let inner = pdf_function_numbers(document, object, "Bounds", size - 1)
      let bounds = [domain[0], ..inner, domain[1]]
      let encode = pdf_function_numbers(document, object, "Encode", size * 2)
      for i in 0..<size {
        guard bounds[i] < bounds[i + 1] else {
          @failure.reject("invalid-pdf", "Unordered PDF stitching bounds")
        }
      }
      let functions = children.map(child => {
        pdf_input_function(document, child, 1, outputs, depth=depth + 1)
      })
      input => {
        let v = input[0]
        let i = for i in 0..<(size - 1) {
          if v < bounds[i + 1] {
            break i
          }
        } nobreak {
          size - 1
        }
        let t = (v - bounds[i]) / (bounds[i + 1] - bounds[i])
        functions[i].eval([
          encode[i * 2] + t * (encode[i * 2 + 1] - encode[i * 2]),
        ])
      }
    }
    4 if !range.is_empty() => pdf_calculator_function(document, object)
    _ =>
      @failure.reject(
        "unsupported-pdf", "Unsupported PDF function and dimensions",
      )
  }
  { domain, range, outputs, evaluate, }
}

///|
fn pdf_calculator_function(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
) -> PdfFunctionEvaluation raise {
  let bytes = stream_bytes(document, object)
  guard bytes.length() <= 4096 else {
    @failure.reject("limit-exceeded", "PDF calculator program exceeds budget")
  }
  let mut depth = 0
  for byte in bytes {
    match byte {
      b'{' => depth += 1
      b'}' => depth -= 1
      _ => ()
    }
    guard depth >= 0 && depth <= 8 else {
      @failure.reject("invalid-pdf", "Invalid PDF calculator procedure nesting")
    }
  }
  guard depth == 0 && object is PdfStreamObject(stream) else {
    @failure.reject("invalid-pdf", "Invalid PDF calculator stream")
  }
  let prepared = @syntax.pdf_stream(
    stream.dictionary.with_entry(pdf_name("Filter"), @syntax.PdfNull),
    @syntax.StreamGot(bytes),
  )
  @pdfcore.sdk_check(bytes.length())
  let function = document.parse_function(prepared)
  input => {
    @pdfcore.sdk_check(bytes.length())
    function.eval(input)
  }
}

///|
fn pdf_sampled_function(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  domain : Array[Double],
  range : Array[Double],
  outputs : Int32,
) -> PdfFunctionEvaluation raise {
  let inputs = domain.length() / 2
  let bits = integer(get(document, object, "BitsPerSample"))
  let sizes = pdf_function_numbers(document, object, "Size", inputs)
  guard range.length() == outputs * 2 &&
    [1, 2, 4, 8, 12, 16, 24, 32].contains(bits) &&
    [@syntax.PdfNull, @syntax.PdfInteger(1)].contains(
      get(document, object, "Order"),
    ) &&
    sizes.all(n => n >= 1 && n <= 4096 && n == n.floor()) else {
    @failure.reject(
      "unsupported-pdf", "Invalid PDF sampled function dimensions",
    )
  }
  let sizes = sizes.map(Double::to_int)
  let strides : Array[Int32] = []
  let mut count = outputs
  for size in sizes {
    guard count <= 262144 / size else {
      @failure.reject(
        "limit-exceeded", "PDF function sample table exceeds budget",
      )
    }
    strides.push(count)
    count *= size
  }
  let default_encode : Array[Double] = []
  for size in sizes {
    default_encode.append([0, (size - 1).to_double()])
  }
  let encode = pdf_function_numbers(
    document,
    object,
    "Encode",
    inputs * 2,
    fallback=Some(default_encode),
  )
  let decode = pdf_function_numbers(
    document,
    object,
    "Decode",
    outputs * 2,
    fallback=Some(range),
  )
  let bytes = stream_bytes(document, object)
  guard bytes.length() == (count * bits + 7) / 8 else {
    @failure.reject("invalid-pdf", "PDF function sample table length differs")
  }
  let max_value = ((1L << bits) - 1).to_double()
  input => {
    let steps = 1 << inputs
    @pdfcore.sdk_check(steps * (inputs + outputs))
    let positions = input.mapi((i, value) => {
      let t = (value - domain[i * 2]) / (domain[i * 2 + 1] - domain[i * 2])
      let mapped = encode[i * 2] + t * (encode[i * 2 + 1] - encode[i * 2])
      mapped.max(0).min((sizes[i] - 1).to_double())
    })
    let output = Array::make(outputs, 0.0)
    for corner in 0..<steps {
      let mut weight = 1.0
      let mut at = 0
      for axis in 0..<inputs {
        let value = positions[axis]
        let low = value.floor().to_int()
        let fraction = value - low.to_double()
        if (corner & (1 << axis)) == 0 {
          at += low * strides[axis]
          weight *= 1 - fraction
        } else {
          at += (low + 1).min(sizes[axis] - 1) * strides[axis]
          weight *= fraction
        }
      }
      if weight != 0 {
        for channel in 0..<outputs {
          let sample = pdf_packed_value(bytes, (at + channel) * bits, bits)
          output[channel] += sample.to_double() * weight / max_value
        }
      }
    }
    output.mapi((i, value) => {
      decode[i * 2] + value * (decode[i * 2 + 1] - decode[i * 2])
    })
  }
}

///|
fn pdf_packed_value(bytes : Bytes, offset : Int32, width : Int32) -> Int64 {
  let mut consumed = 0
  let mut value = 0L
  while consumed < width {
    let at = offset + consumed
    let free = 8 - at % 8
    let bits = free.min(width - consumed)
    let part = (bytes[at / 8].to_int() >> (free - bits)) & ((1 << bits) - 1)
    value = (value << bits) | part.to_int64()
    consumed += bits
  }
  value
}
