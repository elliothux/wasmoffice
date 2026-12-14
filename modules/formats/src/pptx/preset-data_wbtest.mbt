///|
test "DrawingML standard presets resolve the upstream catalog" {
  let names =
    #|accentBorderCallout1 accentBorderCallout2 accentBorderCallout3 accentCallout1 accentCallout2 accentCallout3
    #|actionButtonBackPrevious actionButtonBeginning actionButtonBlank actionButtonDocument actionButtonEnd actionButtonForwardNext
    #|actionButtonHelp actionButtonHome actionButtonInformation actionButtonMovie actionButtonReturn actionButtonSound
    #|arc bentArrow bentConnector2 bentConnector3 bentConnector4 bentConnector5
    #|bentUpArrow bevel blockArc borderCallout1 borderCallout2 borderCallout3
    #|bracePair bracketPair callout1 callout2 callout3 can
    #|chartPlus chartStar chartX chevron chord circularArrow
    #|cloud cloudCallout corner cornerTabs cube curvedConnector2
    #|curvedConnector3 curvedConnector4 curvedConnector5 curvedDownArrow curvedLeftArrow curvedRightArrow
    #|curvedUpArrow decagon diagStripe diamond dodecagon donut
    #|doubleWave downArrow downArrowCallout ellipse ellipseRibbon ellipseRibbon2
    #|flowChartAlternateProcess flowChartCollate flowChartConnector flowChartDecision flowChartDelay flowChartDisplay
    #|flowChartDocument flowChartExtract flowChartInputOutput flowChartInternalStorage flowChartMagneticDisk flowChartMagneticDrum
    #|flowChartMagneticTape flowChartManualInput flowChartManualOperation flowChartMerge flowChartMultidocument flowChartOfflineStorage
    #|flowChartOffpageConnector flowChartOnlineStorage flowChartOr flowChartPredefinedProcess flowChartPreparation flowChartProcess
    #|flowChartPunchedCard flowChartPunchedTape flowChartSort flowChartSummingJunction flowChartTerminator foldedCorner
    #|frame funnel gear6 gear9 halfFrame heart
    #|heptagon hexagon homePlate horizontalScroll irregularSeal1 irregularSeal2
    #|leftArrow leftArrowCallout leftBrace leftBracket leftCircularArrow leftRightArrow
    #|leftRightArrowCallout leftRightCircularArrow leftRightRibbon leftRightUpArrow leftUpArrow lightningBolt
    #|line lineInv mathDivide mathEqual mathMinus mathMultiply
    #|mathNotEqual mathPlus moon nonIsoscelesTrapezoid noSmoking notchedRightArrow
    #|octagon parallelogram pentagon pie pieWedge plaque
    #|plaqueTabs plus quadArrow quadArrowCallout rect ribbon
    #|ribbon2 rightArrow rightArrowCallout rightBrace rightBracket round1Rect
    #|round2DiagRect round2SameRect roundRect rtTriangle smileyFace snip1Rect
    #|snip2DiagRect snip2SameRect snipRoundRect squareTabs star10 star12
    #|star16 star24 star32 star4 star5 star6
    #|star7 star8 straightConnector1 stripedRightArrow sun swooshArrow
    #|teardrop trapezoid triangle upArrowCallout upDownArrow upArrow
    #|upDownArrowCallout uturnArrow verticalScroll wave wedgeEllipseCallout wedgeRectCallout
    #|wedgeRoundRectCallout
  let catalog = names
    .replace_all(old="\n", new=" ")
    .split(" ")
    .filter(name => !name.is_empty())
    .to_array()
  assert_eq(catalog.length(), 187)
  for name in catalog {
    let name = name.trim().to_owned()
    let result = (fn() raise {
      assert_true(supported_shape(name))
      let geometry = read_data_preset(name, None).unwrap()
      for (width, height) in [(160.0, 100.0), (80.0, 160.0)] {
        let frame = geometry.resolve(width, height)
        assert_true(frame.paths.any(path => path.segments.length() > 1))
        let (left, top, right, bottom) = frame.rect
        assert_true(
          [left, top, right, bottom].all(v => !v.is_nan() && !v.is_inf()),
        )
        assert_true(
          frame.sites.all(site => !site.0.is_nan() && !site.1.is_nan()),
        )
        assert_true(
          frame.handles.all(handle => !handle.x.is_nan() && !handle.y.is_nan()),
        )
      }
    })() catch {
      @failure.Failure(message~, ..) => fail("Preset \{name}: \{message}")
      err => fail("Preset \{name}: \{Repr(err)}")
    }
    ignore(result)
  }
}

///|
test "DrawingML preset paths carry independent paint, sites and polar adjustments" {
  let cube = read_data_preset("cube", None).unwrap().resolve(160, 100)
  assert_eq(cube.paths.length(), 4)
  assert_true(cube.paths.any(path => path.fill == "darkenLess" && !path.stroke))
  assert_true(cube.paths.any(path => path.fill == "none" && path.stroke))
  assert_eq(cube.sites.length(), 6)
  let arc = read_data_preset("arc", None).unwrap().resolve(160, 100)
  assert_eq(arc.handles.length(), 2)
  assert_true(
    arc.handles.all(handle => handle.polar && handle.second is Some(_)),
  )
}

///|
test "DrawingML custom geometry resolves separate scales and converts quadratic curves" {
  let source =
    #|<a:custGeom xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
    #|  <a:rect l="l" t="t" r="r" b="b"/>
    #|  <a:pathLst>
    #|    <a:path w="100" h="50" stroke="false" fill="lighten">
    #|      <a:moveTo><a:pt x="0" y="0"/></a:moveTo>
    #|      <a:quadBezTo><a:pt x="50" y="50"/><a:pt x="100" y="0"/></a:quadBezTo>
    #|      <a:close/>
    #|    </a:path>
    #|    <a:path w="10" h="10" fill="none">
    #|      <a:moveTo><a:pt x="0" y="0"/></a:moveTo>
    #|      <a:lnTo><a:pt x="10" y="10"/></a:lnTo>
    #|    </a:path>
    #|  </a:pathLst>
    #|</a:custGeom>
  let doc = @xml.Document::parse(@utf8.encode(source), "shape.xml", 10, 4096)
  let root : Ref = { tree: Tree::new("shape.xml", doc), node: doc.nodes()[0], }
  let geometry = read_custom_geometry(root).resolve(150, 60)
  assert_eq(geometry.paths.length(), 2)
  assert_eq(geometry.paths[0].fill, "lighten")
  assert_false(geometry.paths[0].stroke)
  assert_eq(geometry.paths[1].fill, "none")
  assert_true(geometry.paths[1].stroke)
  guard geometry.paths[0].segments[1] is Cubic(a, b, c, d, x, y) else {
    fail("Expected a cubic equivalent")
  }
  assert_true((a - 50).abs() < 0.0001 && (c - 100).abs() < 0.0001)
  assert_true((b - 40).abs() < 0.0001 && (d - 40).abs() < 0.0001)
  assert_true((x - 150).abs() < 0.0001 && y == 0)
  guard geometry.paths[1].segments[1] is Line(x, y) else {
    fail("Expected a line")
  }
  assert_true((x - 150).abs() < 0.0001 && (y - 60).abs() < 0.0001)
}
