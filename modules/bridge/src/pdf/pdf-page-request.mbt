///|
fn check_pdf_pages_input(
  input : Json,
  field : String,
) -> Unit raise @failure.Failure {
  if input is Object(map) && map.get(field) is Some(Array(items)) {
    guard items.length() <= @model.PageOperationCount else {
      @failure.reject(
        "invalid-operation", "Bounded PDF page identities are required",
      )
    }
  }
}

///|
fn check_pdf_groups_input(input : Json) -> Unit raise @failure.Failure {
  if input is Object(map) && map.get("groups") is Some(Array(groups)) {
    guard groups.length() <= @model.PageOperationCount else {
      @failure.reject(
        "invalid-operation", "Bounded PDF split groups are required",
      )
    }
    for group in groups {
      if group is Array(items) {
        guard items.length() <= @model.PageOperationCount else {
          @failure.reject(
            "invalid-operation", "Bounded PDF page identities are required",
          )
        }
      }
    }
  }
}

///|
fn check_pdf_pages(
  pages : Array[String],
) -> Array[String] raise @failure.Failure {
  guard pages.length() <= @model.PageOperationCount else {
    @failure.reject(
      "invalid-operation", "Bounded PDF page identities are required",
    )
  }
  pages
}

///|
fn check_pdf_page_groups(
  groups : Array[Array[String]],
) -> Array[Array[String]] raise @failure.Failure {
  guard groups.length() <= @model.PageOperationCount else {
    @failure.reject(
      "invalid-operation", "Bounded PDF split groups are required",
    )
  }
  groups.map(check_pdf_pages)
}

///|
fn check_pdf_split_regions(
  regions : Array[@proto.PdfPlacement],
) -> Array[@model.PdfPlacement] raise @failure.Failure {
  guard regions.length() <= @model.PageOperationCount else {
    @failure.reject("invalid-operation", "Bounded split regions are required")
  }
  regions.map(placement_value)
}

///|
fn split_page_key(input : Json?) -> String {
  // Keep the model's invalid-page result for missing or malformed identities.
  match input {
    Some(String(page)) => page
    _ => ""
  }
}
