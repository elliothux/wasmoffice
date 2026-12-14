///|
fn read_slide(
  opc : @opc.Package,
  main : Tree,
  cache : SourceCache,
  tree : Tree,
  media~ : Map[String, Bytes],
  metafiles~ : Map[String, @layout.Metafile] = Map([]),
  index~ : Int32,
  parts~ : Map[String, @xml.Document] = Map([]),
  date_time~ : DateTime? = None,
  reuse~ : Map[Int32, Object] = Map([]),
) -> Slide raise @failure.Failure {
  let page_number = presentation_number(main, index)
  let root = tree.document.nodes()[0]
  guard root.uri == presentation_uri &&
    ["sld", "sldLayout", "sldMaster"].contains(root.name) else {
    @failure.reject("malformed-pptx", "Unknown presentation source root")
  }
  let layout = if root.name == "sld" {
    let layout_part = slide_layout(opc, tree.part, parts).unwrap_or_error(
      @failure.Failure(
        code="malformed-pptx",
        part=tree.part,
        offset=-1,
        message="Missing slide layout",
      ),
    )
    let layout = load_tree(opc, cache, layout_part, parts~)
    ignore(layout.root("sldLayout"))
    Some(layout)
  } else {
    None
  }
  let parent = layout.unwrap_or(tree)
  let master = if root.name == "sldMaster" {
    tree
  } else {
    let master_part = relation(opc, parent.part, "slideMaster", parts~).unwrap_or_error(
      @failure.Failure(
        code="malformed-pptx",
        part=parent.part,
        offset=-1,
        message="Missing slide master",
      ),
    )
    let master = load_tree(opc, cache, master_part, parts~)
    ignore(master.root("sldMaster"))
    master
  }
  let theme_part = relation(opc, master.part, "theme", parts~).unwrap_or_error(
    @failure.Failure(
      code="malformed-pptx",
      part=master.part,
      offset=-1,
      message="Missing master theme",
    ),
  )
  guard master.part != theme_part &&
    tree.part != theme_part &&
    (root.name == "sldMaster" || tree.part != master.part) &&
    layout
    .map(item => {
      item.part != tree.part &&
      item.part != master.part &&
      item.part != theme_part
    })
    .unwrap_or(true) else {
    @failure.reject("malformed-pptx", "Cyclic slide inheritance")
  }
  let layers = [tree]
  if layout is Some(layout) {
    layers.push(layout)
  }
  if master.part != tree.part {
    layers.push(master)
  }
  let theme = {
    ..read_theme(load_tree(opc, cache, theme_part, parts~), layers),
    tables: Some(
      read_table_styles(opc, main, cache, parts) catch {
        @failure.Failure(code="unsupported-table", message~, ..) =>
          { part: None, styles: Map([]), reason: message, }
        error => raise error
      },
    ),
  }
  let defaults = main
    .one(main.document.nodes()[0].id, "defaultTextStyle", uri=presentation_uri)
    .map(node => { tree: main, node, })
  let objects : Array[Object] = []
  let diagnostics : Array[String] = []
  let approximations : Set[String] = Set([])
  let ids : Map[String, Bool] = Map([])
  let identity = @layout.Matrix::identity()
  if master.part != tree.part &&
    flag(root, "showMasterSp", default=true) &&
    layout
    .map(item => flag(item.document.nodes()[0], "showMasterSp", default=true))
    .unwrap_or(true) {
    read_objects(
      opc,
      cache,
      master,
      shape_tree(master).id,
      theme,
      None,
      master,
      defaults,
      identity,
      "Master objects are read-only",
      0,
      objects,
      ids,
      parts,
      page_number,
      date_time,
      media,
      metafiles,
    )
  }
  if layout is Some(layout) && flag(root, "showMasterSp", default=true) {
    read_objects(
      opc,
      cache,
      layout,
      shape_tree(layout).id,
      theme,
      None,
      master,
      defaults,
      identity,
      "Layout objects are read-only",
      0,
      objects,
      ids,
      parts,
      page_number,
      date_time,
      media,
      metafiles,
    )
  }
  read_objects(
    opc,
    cache,
    tree,
    shape_tree(tree).id,
    theme,
    layout,
    master,
    defaults,
    identity,
    "",
    0,
    objects,
    ids,
    parts,
    page_number,
    date_time,
    media,
    metafiles,
    reuse~,
  )
  let mut background = Solid("ffffff")
  for layer in layers {
    let container = layer.required(
      layer.document.nodes()[0].id,
      "cSld",
      uri=presentation_uri,
    )
    if layer.one(container.id, "bg", uri=presentation_uri) is Some(bg) {
      let report = message => {
        let warning = layer.part + ":" + message
        diagnostics.push(warning)
        approximations.insert(warning)
      }
      if layer.one(bg.id, "bgPr", uri=presentation_uri) is Some(properties) {
        background = read_background_fill(
          theme,
          { tree: layer, node: properties, },
          opc~,
          cache~,
          parts~,
          media~,
          report~,
        ) catch {
          @failure.Failure(code="unsupported-style", message~, ..) => {
            diagnostics.push(layer.part + ":" + message)
            Solid("ffffff")
          }
          error => raise error
        }
      } else if layer.one(bg.id, "bgRef", uri=presentation_uri)
        is Some(reference) {
        background = (fn() raise @failure.Failure {
          let resolved = theme_reference(
            theme,
            { tree: layer, node: reference, },
            "fill",
          )
          guard resolved is Some((item, ph)) else {
            @failure.reject("unsupported-style", "Unsupported theme background")
          }
          read_background_fill(
            theme,
            item,
            opc~,
            cache~,
            parts~,
            media~,
            placeholder=Some(ph),
            report~,
          )
        })() catch {
          @failure.Failure(code="unsupported-style", message~, ..) => {
            diagnostics.push(layer.part + ":" + message)
            Solid("ffffff")
          }
          error => raise error
        }
      } else {
        diagnostics.push(layer.part + ":Unsupported background reference")
      }
      break
    }
  }
  let mut read_only = ""
  for index, object in objects {
    if object.source.node.name == "cxnSp" &&
      ["", "Group members are read-only"].contains(object.read_only) {
      let (problem, paint_source) = connector_problem(object, objects)
      if !problem.is_empty() {
        objects[index] = {
          ..object,
          read_only: problem,
          diagnostic: if paint_source {
            object.diagnostic
          } else {
            problem
          },
          approximate: paint_source && object.approximate,
          text_reason: problem,
        }
      }
    }
  }
  for index, object in objects {
    if object.kind == "group" {
      let issue = objects
        .iter()
        .find_first(child => {
          child.source.tree.part == object.source.tree.part &&
          child.source.node.start > object.source.node.start &&
          child.source.node.end < object.source.node.end &&
          (
            (!child.hidden && !child.diagnostic.is_empty()) ||
            [ConnectorOwnerReason, ConnectorPaintTargetReason].contains(
              child.read_only,
            )
          )
        })
      if issue is Some(issue) {
        objects[index] = {
          ..object,
          read_only: if issue.hidden || issue.diagnostic.is_empty() {
            issue.read_only
          } else {
            issue.diagnostic
          },
        }
      }
    }
  }
  for object in objects {
    if object.hidden {
      continue
    }
    if object.projection is Some(_) {
      approximations.insert(object.id + ":3D projection approximated")
    }
    if !object.diagnostic.is_empty() {
      let warning = object.id + ":" + object.diagnostic
      diagnostics.push(warning)
      if object.approximate && !object.missing_drawable() {
        approximations.insert(warning)
      }
    }
    if object.paragraphs.any(p => {
        p.runs.any(run => run.has_date_source() && run.date_field is None)
      }) {
      let warning = object.id +
        ":Date fields require a supported format, language and explicit time"
      diagnostics.push(warning)
      if object.paragraphs.all(p => {
          p.runs.all(run => {
            !run.has_date_source() ||
            run.date_field is Some(_) ||
            !run.text.is_empty()
          })
        }) {
        approximations.insert(warning)
      }
    } else if object.kind != "group" &&
      object.kind != "chart" &&
      object.source.node.name != "cxnSp" &&
      !object.text_reason.is_empty() &&
      !calculated_field_reason(object.text_reason) &&
      object.text_reason != math_text_reason &&
      object.read_only.is_empty() {
      let warning = object.id + ":" + object.text_reason
      diagnostics.push(warning)
      if [
          TransparentTextWarning,
          ImportedVerticalWarning,
          GroupEmptyEffectsReason,
        ].contains(object.text_reason) {
        approximations.insert(warning)
      }
    }
    if object.geometry is None {
      read_only = "Unresolved object bounds prevent direct canvas editing"
    }
  }
  mark_visible_group_members(objects)
  if !tree.ambiguous_ids.is_empty() {
    let warning = "Duplicate native object IDs prevent editing ambiguous references"
    read_only = warning
    diagnostics.push(warning)
    approximations.insert(warning)
  }
  {
    tree,
    date_time: date_time.map(time => time.value),
    hidden: !flag(root, "show", default=true),
    objects,
    reused_objects: reuse,
    object_index: None,
    background,
    diagnostics,
    approximations,
    read_only,
  }
}

///|
fn mark_visible_group_members(objects : Array[Object]) -> Unit {
  if !objects.any(object => object.kind == "group" && !object.hidden) {
    return
  }
  let by_id : Map[String, Int32] = Map([])
  for index, object in objects {
    by_id[object.id] = index
  }
  for object in objects {
    if object.hidden || object.kind == "group" {
      continue
    }
    let mut parent = object.parent
    while by_id.get(parent) is Some(index) {
      let ancestor = objects[index]
      if ancestor.hidden || ancestor.group_has_visible_member {
        break
      }
      if ancestor.kind == "group" {
        objects[index] = { ..ancestor, group_has_visible_member: true, }
      }
      parent = ancestor.parent
    }
  }
}
