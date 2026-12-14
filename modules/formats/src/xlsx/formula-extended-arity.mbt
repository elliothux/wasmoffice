///|
fn extended_formula_arity_valid(name : String, length : Int32) -> Bool {
  for
    arity in [
      extended_text_arity, array_shape_arity, extended_date_arity, financial_arity,
      text_delimiter_arity, extended_statistics_arity, random_array_arity, extended_lookup_arity,
    ] {
    if arity(name) is Some((min, max)) {
      return length >= min && length <= max
    }
  }
  length > 0 || !formula_signatures.any(signature => signature.name == name)
}
