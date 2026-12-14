///|
priv struct Rehearsal {
  times : Map[String, Int32]
  started : Double
}

///|
fn Rehearsal::duration(self : Rehearsal, show : ShowState) -> Int32 {
  (show.elapsed - show.settled.max(self.started))
  .round()
  .max(0)
  .min(3600000)
  .to_int()
}

///|
fn Session::rehearsal_for_scene(
  self : Session,
  start : Bool,
  time : Double,
) -> Rehearsal? raise @failure.Failure {
  if start {
    return Some({ times: Map([]), started: 0, })
  }
  guard self.showing is Some(show) && show.rehearsal is Some(rehearsal) else {
    return None
  }
  let times = rehearsal.times.copy()
  times[self.slides[show.index].tree.part] = rehearsal.duration(
    show.advance(time),
  )
  Some({ times, started: 0, })
}

///|
fn slide_timing_changes(
  tree : Tree,
  ms : Int32,
) -> Array[@xml.SourceChange] raise @failure.Failure {
  if transition_source(tree) is Some(source) {
    return [Some(source.primary), source.fallback].filter_map(item => {
      item.map(node => {
        attribute_change({ tree, node, }, "advTm", ms.to_string())
      })
    })
  }
  let root = tree.root("sld")
  let markup = "<od:transition xmlns:od=\"\{presentation_uri}\" advTm=\"\{ms}\"/>"
  let following = tree.children
    .get(root.id)
    .unwrap_or([])
    .iter()
    .find_first(node => {
      node.uri == presentation_uri && ["timing", "extLst"].contains(node.name)
    })
  [
    if following is Some(node) {
      {
        node: root.id,
        offset: node.start - root.start,
        length: 0,
        xml: markup,
      }
    } else {
      insertion(root, markup)
    },
  ]
}

///|
fn Session::save_rehearsal(
  self : Session,
  time : Double,
) -> Json raise @failure.Failure {
  self.check_candidate_idle()
  guard self.showing is Some(live) && live.rehearsal is Some(rehearsal) else {
    @failure.reject("show-required", "Start a rehearsal first")
  }
  let show = live.advance(time)
  let times = rehearsal.times.copy()
  times[self.slides[show.index].tree.part] = rehearsal.duration(show)
  let slides = self.slides.copy()
  let edits : Array[(String, @xml.Edit)] = []
  for index, slide in self.slides {
    if times.get(slide.tree.part) is Some(ms) &&
      read_slide_advance(slide.tree).after != Some(ms) {
      guard slide.read_only.is_empty() else {
        @failure.reject(
          "protected-content",
          slide.read_only,
          part=slide.tree.part,
        )
      }
      let (candidate, edit) = self.prepare(
        slide,
        slide_timing_changes(slide.tree, ms),
      )
      slides[index] = candidate
      edits.push((slide.tree.part, edit))
    }
  }
  let parts = self.parts.copy()
  if !self.read_show_settings().timings &&
    self.show_properties() is Some(tree) &&
    tree.one(tree.root("presentationPr").id, "showPr", uri=presentation_uri)
    is Some(node) {
    let (document, edit) = tree.document.edit_source([
      attribute_change({ tree, node, }, "useTimings", "1"),
    ])
    parts[tree.part] = document
    edits.push((tree.part, edit))
  }
  if !edits.is_empty() {
    self.commit_slides(
      self.main,
      slides,
      edits,
      self.selection,
      parts~,
      normalize_geometry=false,
    )
  }
  self.showing = None
  self.invalidate_show_frame()
  self.show_drawing = None
  self.show_state(None)
}
