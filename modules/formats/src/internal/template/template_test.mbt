///|
fn parse_json_data(raw : String) -> Json raise {
  @json.parse(raw)
}

///|
fn expect_failure(f : () -> Unit raise @failure.Failure) -> @failure.Failure {
  f() catch {
    err => return err
  }
  abort("Expected template failure")
}

///|
test "plain text and single braces are not template syntax" {
  assert_eq(@template.has_template_syntax("hello {world}"), false)
  assert_eq(@template.has_template_syntax("plain"), false)
  assert_eq(@template.has_template_syntax("{{name}}"), true)
  assert_eq(@template.has_template_syntax("\\{{name\\}}"), true)
  let tokens = @template.parse_tokens("Cost {USD} is 10")
  assert_eq(tokens.length(), 1)
  match tokens[0] {
    Text(s, span) => {
      assert_eq(s, "Cost {USD} is 10")
      assert_eq(span, { startUtf16: 0, endUtf16: 16, })
    }
    _ => fail("Expected single Text token")
  }
  let (out, diags) = @template.render_template(
    "Hello {user}",
    parse_json_data("{}"),
  )
  assert_eq(out, "Hello {user}")
  assert_eq(diags.length(), 0)
}

///|
test "interpolation, literal escapes, and single-pass anti-injection" {
  let data = parse_json_data(
    "{\"user\":{\"name\":\"Alice\"},\"payload\":\"{{secret}}\",\"secret\":\"TOP_SECRET\",\"count\":42}",
  )
  let (out, diags) = @template.render_template(
    "\\{{raw\\}} {{user.name}}={{count}} payload={{payload}}", data,
  )
  assert_eq(out, "{{raw}} Alice=42 payload={{secret}}")
  assert_eq(diags.length(), 0)
}

///|
test "formatters are deterministic without ambient locale or clock" {
  let data = parse_json_data(
    "{\"name\":\"Ada Lovelace\",\"amount\":1234.5,\"neg\":-12.5,\"tiny\":-0.001,\"rate\":0.125,\"ts\":\"2026-03-15T23:30:00Z\",\"day\":\"2026-03-15\",\"tz\":\"2026-03-15T01:00:00-05:00\"}",
  )
  let (out, _) = @template.render_template(
    "{{name | upper}}|{{name | lower}}|{{amount | number}}|{{amount | number:\"0\"}}|{{amount | number:\"3\"}}|{{tiny | number:\"2\"}}|{{amount | currency}}|{{amount | currency:\"EUR\"}}|{{neg | currency:\"USD\"}}|{{amount | currency:\"JPY\"}}|{{rate | percent}}|{{rate | percent:\"1\"}}|{{day | date}}|{{ts | date:\"YYYY-MM-DD HH:mm\"}}",
    data,
    timezone_offset_minutes=120,
  )
  assert_eq(
    out, "ADA LOVELACE|ada lovelace|1234.50|1235|1234.500|0.00|$1,234.50|€1,234.50|-$12.50|¥1,235|13%|12.5%|2026-03-15|2026-03-16 01:30",
  )
  let (tz_out, _) = @template.render_template(
    "{{tz | date:\"YYYY-MM-DD HH:mm\"}}",
    data,
    timezone_offset_minutes=0,
  )
  assert_eq(tz_out, "2026-03-15 06:00")
  let bad_fmt = expect_failure(() => {
    ignore(@template.parse_tokens("{{name | eval}}"))
  })
  assert_eq(@template.has_template_error_span(bad_fmt), true)
  match bad_fmt {
    @failure.Failure(code~, part~, offset~, ..) => {
      assert_eq(code, "invalid-format")
      assert_eq(part, "eval")
      assert_eq(offset, 0)
    }
  }
}

///|
test "conditionals support all comparison operators and logical connectives" {
  let data = parse_json_data(
    "{\"n\":10,\"s\":\"beta\",\"flag\":true,\"empty\":null}",
  )
  let (out, _) = @template.render_template(
    "{{#if n == 10}}eq{{/if}}{{#if n != 5}}ne{{/if}}{{#if n < 20}}lt{{/if}}{{#if n <= 10}}le{{/if}}{{#if n > 5}}gt{{/if}}{{#if n >= 10}}ge{{/if}}{{#if s > \"alpha\" && flag}}and{{/if}}{{#if !flag || empty == null}}or{{/if}}{{#if n == 99}}no{{else}}else{{/if}}",
    data,
  )
  assert_eq(out, "eqneltlegtgeandorelse")
  let (grouped, _) = @template.render_template(
    "{{#if (n == 1 || n == 10) && s == \"beta\"}}ok{{else}}no{{/if}}", data,
  )
  assert_eq(grouped, "ok")
}

///|
test "truthiness distinguishes missing, null, zero, false, empty string, and empty array" {
  let data = parse_json_data(
    "{\"zero\":0,\"f\":false,\"empty\":\"\",\"arr\":[],\"n\":null,\"nonempty\":\"0\",\"one\":[0]}",
  )
  let ctx = @template.TemplateContext::new(data)
  assert_eq(ctx.resolve(["missing"]), None)
  assert_eq(ctx.resolve(["n"]), Some(Json::null()))
  assert_eq(ctx.resolve(["zero"]), Some(Json::number(0.0)))
  assert_eq(ctx.resolve(["f"]), Some(Json::boolean(false)))
  assert_eq(ctx.resolve(["empty"]), Some(Json::string("")))
  assert_eq(ctx.resolve(["arr"]), Some(Json::array([])))
  let (out, _) = @template.render_template(
    "{{#if missing}}1{{else}}0{{/if}}{{#if n}}1{{else}}0{{/if}}{{#if zero}}1{{else}}0{{/if}}{{#if f}}1{{else}}0{{/if}}{{#if empty}}1{{else}}0{{/if}}{{#if arr}}1{{else}}0{{/if}}{{#if nonempty}}1{{else}}0{{/if}}{{#if one}}1{{else}}0{{/if}}",
    data,
  )
  assert_eq(out, "00000011")
  let (strict_eq, _) = @template.render_template(
    "{{#if zero == false}}bad{{else}}ok{{/if}}|{{#if empty == false}}bad{{else}}ok{{/if}}|{{#if missing == 0}}bad{{else}}ok{{/if}}",
    data,
  )
  assert_eq(strict_eq, "ok|ok|ok")
}

///|
test "each handles 0, 1, 3 items, current item, and nested loops" {
  let data = parse_json_data(
    "{\"none\":[],\"one\":[\"solo\"],\"groups\":[{\"name\":\"A\",\"tags\":[\"x\",\"y\"]},{\"name\":\"B\",\"tags\":[\"z\"]},{\"name\":\"C\",\"tags\":[]}]}",
  )
  let (out, _) = @template.render_template(
    "[{{#each none}}{{.}}{{/each}}][{{#each one}}{{this}}{{/each}}][{{#each groups}}{{name}}:{{#each tags}}{{.}},{{/each}};{{/each}}]",
    data,
  )
  assert_eq(out, "[][solo][A:x,y,;B:z,;C:;]")
}

///|
test "missing policy Error fails with span and Empty records diagnostic" {
  let data = parse_json_data("{\"present\":\"ok\"}")
  let err = expect_failure(() => {
    ignore(@template.render_template("Hi {{user.name}}", data))
  })
  assert_eq(@template.has_template_error_span(err), true)
  match err {
    @failure.Failure(code~, part~, offset~, ..) => {
      assert_eq(code, "missing-field")
      assert_eq(part, "user.name")
      assert_eq(offset, 3)
    }
  }
  let (out, diags) = @template.render_template(
    "Hi {{user.name}}!",
    data,
    missing=@template.MissingPolicy::Empty,
  )
  assert_eq(out, "Hi !")
  assert_eq(diags.length(), 1)
  assert_eq(diags[0].code, "missing-field")
  assert_eq(diags[0].field, "user.name")
  assert_eq(diags[0].startUtf16, 3)
  assert_eq(diags[0].endUtf16, 16)
}

///|
test "security rejects prototype segments, indexing, calls, assignment, and non-finite numbers" {
  let bad_cases = [
    "{{__proto__.polluted}}", "{{a.constructor}}", "{{a.prototype.x}}", "{{a[0]}}",
    "{{#if fn()}}x{{/if}}", "{{#if a.b(1)}}x{{/if}}", "{{#if x = 1}}x{{/if}}", "{{#if x += 1}}x{{/if}}",
    "{{#if x == NaN}}x{{/if}}", "{{#if x == Infinity}}x{{/if}}", "{{#if x == 1e999}}x{{/if}}",
    "{{@image ../secret}}", "{{@image __proto__}}",
  ]
  for src in bad_cases {
    let err = expect_failure(() => ignore(@template.parse_tokens(src)))
    assert_eq(@template.has_template_error_span(err), true)
  }
  let data = parse_json_data("{\"__proto__\":{\"bad\":\"nope\"}}")
  let ctx = @template.TemplateContext::new(data)
  assert_eq(ctx.resolve(["__proto__", "bad"]), None)
  let non_obj = expect_failure(() => {
    ignore(@template.TemplateContext::new(Json::array([])))
  })
  match non_obj {
    @failure.Failure(code~, ..) => assert_eq(code, "invalid-data")
  }
}

///|
test "nesting depth allows 8 and rejects 9" {
  let mut depth8 = ""
  for i = 0; i < 8; i = i + 1 {
    depth8 += "{{#if ok}}"
  }
  depth8 += "deep"
  for i = 0; i < 8; i = i + 1 {
    depth8 += "{{/if}}"
  }
  let data = parse_json_data("{\"ok\":true}")
  let (out, _) = @template.render_template(depth8, data)
  assert_eq(out, "deep")
  let depth9 = "{{#if ok}}" + depth8 + "{{/if}}"
  let err = expect_failure(() => ignore(@template.parse_template(depth9)))
  match err {
    @failure.Failure(code~, ..) => assert_eq(code, "limit-exceeded")
  }
}

///|
test "maxExpandedUnits enforces exact boundary and +1 failure" {
  let limits : @template.TemplateLimits = {
    maxDepth: 8,
    maxExpandedUnits: 3,
    maxDecodedImageBytes: 1024,
    maxOutputBytes: 1024,
  }
  let ok_data = parse_json_data("{\"items\":[1,2,3]}")
  let (out, _) = @template.render_template(
    "{{#each items}}{{.}}{{/each}}",
    ok_data,
    limits~,
  )
  assert_eq(out, "123")
  let over_data = parse_json_data("{\"items\":[1,2,3,4]}")
  let err = expect_failure(() => {
    ignore(
      @template.render_template(
        "{{#each items}}{{.}}{{/each}}",
        over_data,
        limits~,
      ),
    )
  })
  match err {
    @failure.Failure(code~, ..) => assert_eq(code, "limit-exceeded")
  }
  let bad_limits = expect_failure(() => {
    let invalid : @template.TemplateLimits = {
      maxDepth: 0,
      maxExpandedUnits: 1,
      maxDecodedImageBytes: 1,
      maxOutputBytes: 1,
    }
    invalid.validate()
  })
  match bad_limits {
    @failure.Failure(code~, ..) => assert_eq(code, "invalid-limit")
  }
}

///|
test "schema extraction resolves relative paths and marks conditional fields optional" {
  let tokens = @template.parse_tokens(
    "{{user.name}} {{@image brand.logo}} {{#if vip}}{{discount}}{{else}}{{note}}{{/if}} {{#each items}}{{title}} {{#if on_sale}}{{sale_price}}{{/if}}{{/each}}",
  )
  let fields = @template.extract_schema(tokens)
  fn find(path : String) -> @template.TemplateSchemaField? {
    for f in fields {
      if f.path == path {
        return Some(f)
      }
    }
    None
  }
  match find("user") {
    Some(f) => {
      assert_eq(f.kind, "object")
      assert_eq(f.required, true)
    }
    None => fail("missing user object field")
  }
  match find("user.name") {
    Some(f) => {
      assert_eq(f.kind, "value")
      assert_eq(f.required, true)
    }
    None => fail("missing user.name")
  }
  match find("brand.logo") {
    Some(f) => {
      assert_eq(f.kind, "image")
      assert_eq(f.required, true)
    }
    None => fail("missing brand.logo")
  }
  match find("vip") {
    Some(f) => {
      assert_eq(f.kind, "bool")
      assert_eq(f.required, true)
    }
    None => fail("missing vip")
  }
  match find("discount") {
    Some(f) => assert_eq(f.required, false)
    None => fail("missing discount")
  }
  match find("note") {
    Some(f) => assert_eq(f.required, false)
    None => fail("missing note")
  }
  match find("items") {
    Some(f) => {
      assert_eq(f.kind, "array")
      assert_eq(f.required, true)
    }
    None => fail("missing items")
  }
  match find("items.title") {
    Some(f) => {
      assert_eq(f.kind, "value")
      assert_eq(f.required, true)
    }
    None => fail("missing items.title")
  }
  match find("items.sale_price") {
    Some(f) => assert_eq(f.required, false)
    None => fail("missing items.sale_price")
  }
}

///|
test "parse_template rejects unmatched and duplicate control blocks" {
  let bad = [
    "{{/if}}", "{{/each}}", "{{else}}", "{{#if a}}x", "{{#each a}}x", "{{#if a}}{{/each}}",
    "{{#each a}}{{/if}}", "{{#if a}}1{{else}}2{{else}}3{{/if}}", "{{#each a}}{{else}}{{/each}}",
    "{{unclosed",
  ]
  for src in bad {
    let err = expect_failure(() => ignore(@template.parse_template(src)))
    assert_eq(@template.has_template_error_span(err), true)
  }
}
