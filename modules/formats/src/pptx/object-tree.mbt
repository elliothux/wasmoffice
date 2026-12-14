///|
fn read_objects(
  opc : @opc.Package,
  cache : SourceCache,
  tree : Tree,
  parent_node : Int32,
  theme : Theme,
  layout : Tree?,
  master : Tree,
  defaults : Ref?,
  parent : @layout.Matrix,
  reason : String,
  depth : Int32,
  output : Array[Object],
  ids : Map[String, Bool],
  parts : Map[String, @xml.Document],
  page_number : String,
  date_time : DateTime?,
  media : Map[String, Bytes],
  metafiles : Map[String, @layout.Metafile],
  ancestor_hidden~ : Bool = false,
  reuse~ : Map[Int32, Object] = Map([]),
) -> Unit raise @failure.Failure {
  guard depth <= 16 else {
    @failure.reject("limit-exceeded", "Group depth exceeds 16")
  }
  for wrapper in tree.children.get(parent_node).unwrap_or([]) {
    let compatibility : Ref = { tree, node: wrapper, }
    let alternate = compatibility.chart_ex_alternate()
    let node = alternate.map(item => item.0).unwrap_or(wrapper)
    if ["nvGrpSpPr", "grpSpPr", "extLst"].contains(node.name) {
      continue
    }
    guard ids.length() < 4096 else {
      @failure.reject("limit-exceeded", "Slide objects exceed 4096")
    }
    let source : Ref = { tree, node, }
    if reuse.get(node.id) is Some(cached) {
      guard !ids.contains(cached.id) else {
        @failure.reject(
          "malformed-pptx",
          "Duplicate object identity",
          part=tree.part,
        )
      }
      ids[cached.id] = true
      output.push(cached.rebase(source))
      continue
    }
    let ph = placeholder(source)
    if !reason.is_empty() && ph is Some(_) {
      continue
    }
    let chain = [source]
    if ph is Some(ph) {
      if layout is Some(layout) &&
        matching(layout, ph, false, allow_cross_type=true) is Some(item) {
        chain.push(item)
      }
      if tree.part != master.part &&
        matching(master, ph, true, allow_cross_type=true) is Some(item) {
        chain.push(item)
      }
    }
    let object = read_object(
      opc,
      cache,
      theme,
      chain,
      master,
      defaults,
      parent,
      reason,
      parts,
      page_number,
      date_time,
      media,
      metafiles~,
      ancestor_hidden~,
      may_have_placeholder=ph is Some(_),
    )
    let object = if alternate is Some((_, fallback)) && object.chart is None {
      let preview = read_object(
        opc,
        cache,
        theme,
        [{ tree, node: fallback, }],
        master,
        defaults,
        parent,
        "Extended chart fallback is read-only",
        parts,
        page_number,
        date_time,
        media,
        metafiles~,
        ancestor_hidden~,
        may_have_placeholder=false,
      )
      { ..preview, approximate: true, diagnostic: object.diagnostic, }
    } else {
      object
    }
    let object = read_ole_preview(opc, cache, object, parts, media) catch {
      @failure.Failure(code~, message~, ..) if [
          "unsupported-image", "unsupported-style",
        ].contains(code) =>
        {
          ..object,
          diagnostic: message,
          approximate: false,
          read_only: message,
          text_reason: message,
        }
      error => raise error
    }
    guard !ids.contains(object.id) else {
      @failure.reject(
        "malformed-pptx",
        "Duplicate object identity",
        part=tree.part,
      )
    }
    ids[object.id] = true
    let preview = read_diagram_preview(
      opc, cache, object, theme, master, defaults, parts, page_number, date_time,
      media,
    ) catch {
      @failure.Failure(code="unsupported-style", message~, ..) =>
        Some([
          {
            ..object,
            diagnostic: message,
            approximate: false,
            read_only: message,
            text_reason: message,
          },
        ])
      error => raise error
    }
    if preview is Some(objects) {
      for item in objects {
        if item.id != object.id {
          guard ids.length() < 4096 && !ids.contains(item.id) else {
            @failure.reject(
              "limit-exceeded", "SmartArt preview objects exceed budget",
            )
          }
          ids[item.id] = true
        }
        output.push(item)
      }
    } else if object.kind == "group" && object.geometry is Some(geometry) {
      let first = output.length()
      read_objects(
        opc,
        cache,
        tree,
        node.id,
        theme,
        None,
        master,
        defaults,
        group_matrix(source, geometry),
        reason,
        depth + 1,
        output,
        ids,
        parts,
        page_number,
        date_time,
        media,
        metafiles,
        ancestor_hidden=object.hidden,
      )
      let problem = source.group_problem()
      let text_problem = if !problem.is_empty() {
        problem
      } else {
        source.group_text_reason()
      }
      if !text_problem.is_empty() {
        for i in first..<output.length() {
          output[i] = { ..output[i], text_reason: text_problem, }
        }
      }
      let blocked = if !object.read_only.is_empty() &&
        object.read_only != "Group members are read-only" {
        object.read_only
      } else if !problem.is_empty() {
        problem
      } else {
        output[first:]
        .iter()
        .find_first(child => {
          (!child.hidden && !child.diagnostic.is_empty()) ||
          child.read_only == "Object transform is locked" ||
          child.read_only == ConnectorBendReason
        })
        .map(child => {
          if child.hidden || child.diagnostic.is_empty() {
            child.read_only
          } else {
            child.diagnostic
          }
        })
        .unwrap_or(object.read_only)
      }
      output.push({
        ..object,
        read_only: blocked,
        diagnostic: problem,
        approximate: [GroupGradientReason, GroupEmptyEffectsReason].contains(
          problem,
        ),
        text_reason: "Groups do not have a text frame",
      })
    } else {
      output.push(object)
    }
  }
}
