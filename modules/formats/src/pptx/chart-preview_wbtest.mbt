///|
test "PPTX native cache preview paints an automatic line chart title without opening chart edits" {
  let budget = @archive.Budget::default()
  let blank = Session::create(budget)
  defer blank.close()
  let opc = @opc.Package::open(blank.save(0), budget)
  defer opc.close()
  let part = "ppt/charts/chart1.xml"
  let raw =
    $|<c:chartSpace xmlns:c="\{chart_uri}"><c:chart><c:title><c:overlay val="0"/></c:title><c:autoTitleDeleted val="0"/>
    $|<c:plotArea><c:lineChart><c:grouping val="standard"/><c:ser><c:idx val="0"/><c:order val="0"/>
    $|TITLE<c:cat><c:strLit><c:ptCount val="2"/><c:pt idx="0"><c:v>A</c:v></c:pt><c:pt idx="1"><c:v>B</c:v></c:pt></c:strLit></c:cat>
    $|<c:val><c:numLit><c:formatCode>General</c:formatCode><c:ptCount val="2"/><c:pt idx="0"><c:v>2</c:v></c:pt><c:pt idx="1"><c:v>4</c:v></c:pt></c:numLit></c:val>
    $|</c:ser><c:axId val="1"/><c:axId val="2"/></c:lineChart>
    $|<c:catAx><c:axId val="1"/><c:scaling/><c:axPos val="b"/></c:catAx>
    $|<c:valAx><c:axId val="2"/><c:scaling/><c:axPos val="l"/></c:valAx>
    $|</c:plotArea><c:dispBlanksAs val="gap"/></c:chart></c:chartSpace>
  for
    (markup, expected) in [
      ("", "Diagram Title"),
      ("<c:tx><c:v>Quarterly volume</c:v></c:tx>", "Quarterly volume"),
    ] {
    let xml = @xml.Document::parse(
      @utf8.encode(raw.replace(old="TITLE", new=markup)),
      part,
      64,
      1048576,
    )
    let chart = @chart.read_native_cartesian_preview(
      opc,
      part,
      Map([(part, xml)]),
      ["336699"],
      _ => ("000000", 1.0),
    )
    assert_true(chart.uses_cartesian_preview())
    assert_eq(chart.data.title, expected)
    assert_eq(chart.data.kind, "line")
    assert_eq(chart.data.categories, ["A", "B"])
    assert_eq(chart.data.series[0].values, [Some(2.0), Some(4.0)])
    try @chart.read_data(part, xml) catch {
      @failure.Failure(code="unsupported-chart", ..) => ()
      error => raise error
    } noraise {
      _ =>
        fail("A cached native preview must remain outside canonical admission")
    }
  }
}
