///|
test "DrawingML evaluates each guide operator with fixed numeric expectations" {
  let guides = drawingml_geometry_variables(160, 100)
  for
    (formula, expected) in [
      ("val wd4", 40.0),
      ("+- w h 30", 230.0),
      ("*/ 7 6 3", 14.0),
      ("+/ 4 10 7", 2.0),
      ("?: -2 11 13", 13.0),
      ("?: 2 11 13", 11.0),
      ("abs -15", 15.0),
      ("at2 1 1", 2700000.0),
      ("cat2 10 3 4", 6.0),
      ("cos 10 cd3", -5.0),
      ("max r b", 160.0),
      ("min ls ss", 100.0),
      ("mod 3 4 12", 13.0),
      ("pin 8 21 20", 20.0),
      ("sat2 10 3 4", 8.0),
      ("sin 12 cd4", 12.0),
      ("sqrt 625", 25.0),
      ("tan 10 cd8", 10.0),
    ] {
    assert_true(
      (drawingml_guide_formula(formula, guides) - expected).abs() < 0.00001,
      msg=formula,
    )
  }
  try drawingml_guide_formula("*/ 1 2 0", guides) catch {
    @failure.Failure(code="unsupported-geometry", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Zero divisor must fail for custom guides")
  }
}
