///|
test "upstream SmartArt updates labels, graph, and drawing in one native history item" {
  guard @env.get_env_var("WASMOFFICE_P19_SMARTART_ORIGINAL") is Some(path) else {
    return
  }
  p19_test_smartart(path) catch {
    @failure.Failure(code~, message~, ..) => fail("\{code}: \{message}")
    error => raise error
  }
}

///|
fn p19_test_smartart(path : String) -> Unit raise {
  let budget = @archive.Budget::default()
  let before = @fs.read_file_to_bytes(path)
  let session = Session::open(before, budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let (slide, diagram) = session.slides
    .iter()
    .filter_map(slide => {
      slide.objects
      .iter()
      .find_first(object => object.kind == "diagram")
      .map(object => (slide.tree.part, object.id))
    })
    .next()
    .unwrap()
  ignore(session.select(session.revision, slide, diagram, "object", 0, 0))
  assert_eq(session.save(session.revision), before)
  let source = session.diagram_edit_source(
    session.current().object(diagram),
    session.relationships(),
  )
  let cached = source.drawing.unwrap().part
  let model = source.model.tree.part
  let key = source.nodes[0].0.key
  p19_test_edit(session, probe, DiagramText(key, "Edited & reviewed"))
  let edited = session.save(session.revision)
  let opc = @opc.Package::open(edited, budget)
  defer opc.close()
  for path in [model, cached] {
    let tree = opc.xml(path)
    assert_true(
      tree
      .nodes()
      .any(node => node.name == "t" && node.text == "Edited & reviewed"),
    )
  }
  p19_test_edit(
    session,
    probe,
    DiagramStructure(key, "addSibling", "Added node"),
  )
  let added = session.save(session.revision)
  let reopened = Session::open(added, budget)
  defer reopened.close()
  ignore(reopened.select(reopened.revision, slide, diagram, "object", 0, 0))
  let source_after = reopened.diagram_edit_source(
    reopened.current().object(diagram),
    reopened.relationships(),
  )
  assert_eq(source_after.nodes.length(), source.nodes.length() + 1)
  assert_eq(source_after.nodes[0].0.key, key)
  let added_node = source_after.nodes[1].0
  let targets = source_after.text_targets(added_node)
  assert_eq(targets.length(), 2)
  assert_true(
    targets.all(target => target.1.unwrap().node.text == "Added node"),
  )
  p19_test_edit(reopened, probe, DiagramStructure(added_node.key, "delete", ""))
  let deleted = reopened.diagram_edit_source(
    reopened.current().object(diagram),
    reopened.relationships(),
  )
  assert_eq(
    deleted.nodes.map(item => item.0.key),
    source.nodes.map(item => item.0.key),
  )
  ignore(session.undo(session.revision))
  assert_eq(session.save(session.revision), edited)
  ignore(session.undo(session.revision))
  assert_eq(session.save(session.revision), before)
  ignore(session.undo(session.revision, redo=true))
  ignore(session.undo(session.revision, redo=true))
  assert_eq(session.save(session.revision), added)
  if @env.get_env_var("WASMOFFICE_P19_SMARTART_SAVED") is Some(output) {
    @fs.write_bytes_to_file(output, added)
  }
}

///|
test "upstream SmartArt without a drawing creates a cache and restores exact history" {
  guard @env.get_env_var("WASMOFFICE_P19_SMARTART_ORIGINAL") is Some(path) else {
    return
  }
  p19_test_cacheless(path) catch {
    @failure.Failure(code~, message~, ..) => fail("\{code}: \{message}")
    error => raise error
  }
}

///|
fn p19_test_cacheless(path : String) -> Unit raise {
  let budget = @archive.Budget::default()
  let opc = @opc.Package::open(@fs.read_file_to_bytes(path), budget)
  defer opc.close()
  let part = "ppt/diagrams/data1.xml"
  let model = opc.xml(part)
  let root = model.nodes()[0]
  let extension = model
    .nodes()
    .iter()
    .find_first(node => {
      node.parent == root.id && node.uri == diagram_uri && node.name == "extLst"
    })
    .unwrap()
  let (model, _) = model.edit_source([
    {
      node: root.id,
      offset: extension.start - root.start,
      length: extension.end - extension.start,
      xml: "",
    },
  ])
  let original = opc.save(Map([(part, model.bytes())]))
  let session = Session::open(original, budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let (slide, diagram) = session.slides
    .iter()
    .filter_map(slide => {
      slide.objects
      .iter()
      .find_first(object => object.kind == "diagram")
      .map(object => (slide.tree.part, object.id))
    })
    .next()
    .unwrap()
  ignore(session.select(session.revision, slide, diagram, "object", 0, 0))
  let frame = session.current().object(diagram)
  let source = session.diagram_edit_source(frame, session.relationships())
  assert_true(source.drawing is None)
  assert_true(frame.approximate)
  p19_test_edit(
    session,
    probe,
    DiagramStructure(
      source.nodes[0].0.key,
      "addSibling",
      "Model cache restored",
    ),
  )
  let saved = session.save(session.revision)
  let reopened = Session::open(saved, budget)
  defer reopened.close()
  ignore(reopened.select(reopened.revision, slide, diagram, "object", 0, 0))
  let source = reopened.diagram_edit_source(
    reopened.current().object(diagram),
    reopened.relationships(),
  )
  assert_true(source.drawing is Some(_))
  let targets = source.text_targets(source.nodes[1].0)
  assert_eq(targets.length(), 2)
  assert_true(
    targets.all(target => target.1.unwrap().node.text == "Model cache restored"),
  )
  ignore(session.undo(session.revision))
  assert_eq(session.save(session.revision), original)
  ignore(session.undo(session.revision, redo=true))
  assert_eq(session.save(session.revision), saved)
}

///|
test "PPTX organization chart honors one-sided and paired hanging branches" {
  let definition = "<dgm:layoutDef xmlns:dgm=\"\{diagram_uri}\" uniqueId=\"urn:microsoft.com/office/officeart/2005/8/layout/orgChart1\"><dgm:layoutNode><dgm:varLst><dgm:dir val=\"norm\"/></dgm:varLst></dgm:layoutNode></dgm:layoutDef>"
  let layout_doc = @xml.Document::parse(
    @utf8.encode(definition),
    "layout.xml",
    16,
    65536,
  )
  let layout = Tree::new("layout.xml", layout_doc)
  for branch in ["l", "r", "hang"] {
    let model = "<dgm:dataModel xmlns:dgm=\"\{diagram_uri}\"><dgm:ptLst><dgm:pt modelId=\"doc\" type=\"doc\"/><dgm:pt modelId=\"boss\"/><dgm:pt modelId=\"a\"/><dgm:pt modelId=\"b\"/><dgm:pt modelId=\"c\"/><dgm:pt modelId=\"helper\" type=\"asst\"/><dgm:pt modelId=\"boss-layout\" type=\"pres\"><dgm:prSet presAssocID=\"boss\" presName=\"hierRoot1\"><dgm:presLayoutVars><dgm:hierBranch val=\"\{branch}\"/></dgm:presLayoutVars></dgm:prSet></dgm:pt></dgm:ptLst><dgm:cxnLst><dgm:cxn modelId=\"1\" srcId=\"doc\" destId=\"boss\"/><dgm:cxn modelId=\"2\" srcId=\"boss\" destId=\"a\" srcOrd=\"0\"/><dgm:cxn modelId=\"3\" srcId=\"boss\" destId=\"b\" srcOrd=\"1\"/><dgm:cxn modelId=\"4\" srcId=\"boss\" destId=\"c\" srcOrd=\"2\"/><dgm:cxn modelId=\"5\" srcId=\"boss\" destId=\"helper\" srcOrd=\"3\"/></dgm:cxnLst></dgm:dataModel>"
    let document = @xml.Document::parse(
      @utf8.encode(model),
      "data.xml",
      16,
      65536,
    )
    let tree = Tree::new("data.xml", document)
    let root : Ref = { tree, node: document.nodes()[0], }
    let branches = diagram_org_chart_branches(layout, root)
    let items = diagram_template_placements(
      diagram_content(root),
      "hierarchy",
      branches,
    )
    guard items is [boss, assistant, a, b, c] else {
      fail("Expected five node boxes")
    }
    assert_eq(assistant.node.key, "helper")
    assert_true(boss.y < assistant.y && assistant.y < a.y && c.y > a.y)
    if branch == "hang" {
      assert_true(a.x < boss.x && b.x > boss.x)
      assert_eq(a.y, b.y)
      assert_eq(a.x, c.x)
    } else {
      assert_true(a.y < b.y && b.y < c.y)
      assert_eq(a.x, b.x)
      assert_eq(a.x, c.x)
      assert_eq(a.x < boss.x, branch == "l")
    }
    assert_true(
      items.all(item => {
        item.x >= 0 &&
        item.x + item.width <= 1 &&
        item.y >= 0 &&
        item.y + item.height <= 1
      }),
    )
  }
}
