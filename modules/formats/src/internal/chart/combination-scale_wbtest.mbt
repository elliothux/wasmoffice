///|
test "native Cartesian preview computes automatic bounds using the stored major unit" {
  let data : @layout.ChartData = {
    kind: "column",
    hole_size: None,
    legend: "none",
    title: "",
    label: "",
    categories: ["Q1", "Q2", "Q3", "Q4"],
    series: [
      { name: "Volume", values: [Some(10), Some(14), Some(18), Some(25)], },
    ],
  }
  assert_eq(line_scale(data), (0.0, 30.0, 5.0))
  assert_eq(line_scale(data, major_unit=6.5), (0.0, 32.5, 6.5))
  assert_eq(
    line_scale({ ..data, series: [{ name: "A", values: [Some(1), Some(3)], }], }),
    (0.0, 3.5, 0.5),
  )
  assert_eq(
    line_scale({
      ..data,
      kind: "line",
      series: [{ name: "A", values: [Some(1), Some(5)], }],
    }),
    (0.0, 6.0, 1.0),
  )
}

///|
test "native Cartesian preview retains a bounded inner plot and explicit axis paint" {
  let part = "ppt/charts/chart1.xml"
  let source =
    $|<c:plotArea xmlns:c="\{chart_uri}" xmlns:a="\{drawing_uri}">
    $|<c:layout><c:manualLayout><c:layoutTarget val="inner"/><c:xMode val="edge"/><c:yMode val="edge"/>
    $|<c:wMode val="edge"/><c:x val="0.125"/><c:y val="0.25"/><c:w val="0.875"/><c:h val="0.625"/>
    $|</c:manualLayout></c:layout>
    $|<c:valAx><c:axId val="2"/><c:scaling/><c:axPos val="l"/>
    $|<c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz="2200"><a:solidFill><a:srgbClr val="174268"/></a:solidFill><a:latin typeface="Arial"/></a:defRPr></a:pPr></a:p></c:txPr>
    $|<c:majorGridlines><c:spPr><a:ln w="31750" cap="flat"><a:solidFill><a:srgbClr val="607890"/></a:solidFill><a:prstDash val="solid"/></a:ln></c:spPr></c:majorGridlines>
    $|<c:spPr><a:ln><a:noFill/></a:ln></c:spPr></c:valAx></c:plotArea>
  let doc = @xml.Document::parse(@utf8.encode(source), part, 64, 1048576)
  let tree = Tree::new(part, doc)
  let plot : Ref = { tree, node: tree.root("plotArea"), }
  let manual = preview_inner_plot(plot)
  let bounds = manual.rect
  assert_true(manual.width_edge && !manual.height_edge)
  assert_eq(
    (bounds.x, bounds.y, bounds.width, bounds.height),
    (0.125, 0.25, 0.75, 0.625),
  )
  let axis = combination_axis(chart_child(plot, "valAx"), true)
  guard axis.text is Some(style) else {
    fail("Missing native axis label style")
  }
  assert_eq((style.font, style.size, style.color), ("Arial", 22.0, "174268"))
  assert_eq(axis.grid_pen, Some(("607890", 2.5)))
  assert_eq(axis.pen, Some(("", 0.0)))
}

///|
test "native Cartesian columns clip signed values before painting reversed axes" {
  let series : CombinationSeries = {
    categories: ["A", "B"],
    values: { name: "Sales", values: [Some(-50), Some(50)], },
    color: ("207CC7", 1),
    marker: false,
    labels: false,
  }
  let group : CombinationGroup = {
    kind: "column",
    category_axis: "1",
    value_axis: "2",
    gap: 1,
    overlap: 0,
    series: [series],
  }
  let plot : @layout.Border = { x: 20, y: 30, width: 120, height: 80, }
  let axis : CombinationScale = { low: -10, high: 10, unit: 5, reversed: true, }
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let solid : Array[@layout.PositionedPrimitive] = []
  group.paint(2, plot, axis, true, false, probe, {}, solid)
  guard solid is [Rectangle(negative), Rectangle(positive)] else {
    fail("Expected two opaque columns")
  }
  assert_eq(
    (negative.x, negative.y, negative.width, negative.height, negative.color),
    (95.0, 30.0, 30.0, 40.0, "207CC7"),
  )
  assert_eq(
    (positive.x, positive.y, positive.width, positive.height),
    (35.0, 70.0, 30.0, 40.0),
  )
  let translucent : Array[@layout.PositionedPrimitive] = []
  { ..group, series: [{ ..series, color: ("207CC7", 0.5), }], }.paint(
    2,
    plot,
    axis,
    true,
    false,
    probe,
    {},
    translucent,
  )
  guard translucent
    is [
      Path(
        [
          Move(95.0, 70.0),
          Line(95.0, 30.0),
          Line(125.0, 30.0),
          Line(125.0, 70.0),
          Close,
        ],
        "207CC7",
        "",
        0.0,
        style,
      ),
      _,
    ] &&
    style.fillAlpha == 0.5 else {
    fail("Expected the clipped translucent column to retain opacity")
  }
}
