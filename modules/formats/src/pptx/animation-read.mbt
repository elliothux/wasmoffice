///|
pub const SlideAnimationCount : Int32 = 128

///|
#derive(Eq)
pub(all) struct SlideAnimation {
  object : String
  kind : String
  trigger : String
  delay : Int32
  duration : Int32
  repeat : Int32
  params : Array[Double]
  path : String?
}

///|
pub extend SlideAnimation with Eq::{equal, not_equal}

///|
pub impl ToJson for SlideAnimation with fn to_json(self) {
  let value : Map[String, Json] = {
    "object": Json(self.object),
    "kind": Json(self.kind),
    "trigger": Json(self.trigger),
    "delay": Json(self.delay),
    "duration": Json(self.duration),
    "repeat": Json(self.repeat),
    "params": Json::array(self.params.map(v => Json(v))),
  }
  if self.path is Some(path) {
    value["path"] = Json(path)
  }
  Json::object(value)
}

///|
fn animation_check(
  tree : Tree,
  node : @xml.Node,
  name : String,
  attributes : Array[String],
  children : Array[String],
) -> Unit raise @failure.Failure {
  guard node.uri == presentation_uri &&
    node.name == name &&
    node.text.trim().is_empty() &&
    node.attributes.all(a => a.uri.is_empty() && attributes.contains(a.name)) &&
    tree.children
    .get(node.id)
    .unwrap_or([])
    .all(child => child.uri == presentation_uri && children.contains(child.name)) else {
    @failure.reject(
      "protected-content", "Extended object animation is protected",
    )
  }
}

///|
fn animation_value(
  node : @xml.Node,
  name : String,
  value : String,
) -> Unit raise @failure.Failure {
  guard node.attribute(name) == Some(value) else {
    @failure.reject("protected-content", "Unsupported animation " + name)
  }
}

///|
fn animation_child(
  tree : Tree,
  node : @xml.Node,
  name : String,
) -> @xml.Node raise @failure.Failure {
  tree.required(node.id, name, uri=presentation_uri)
}

///|
fn validate_animations(
  slide : Slide,
  items : Array[SlideAnimation],
) -> Unit raise @failure.Failure {
  guard items.length() <= SlideAnimationCount else {
    @failure.reject("limit-exceeded", "Slide animations exceed 128")
  }
  for item in items {
    if item.path is Some(path) {
      guard item.kind == "move" else {
        @failure.reject(
          "invalid-operation", "Only motion effects accept a path",
        )
      }
      ignore(parse_motion_path(path, 1, 1))
    }
    guard [
        "appear", "disappear", "fadeIn", "fadeOut", "scale", "rotate", "move", "flyIn",
        "flyOut", "mediaPlay", "mediaPause", "mediaStop",
      ].contains(item.kind) &&
      ["click", "with", "after"].contains(item.trigger) &&
      item.delay >= 0 &&
      item.delay <= 60000 &&
      item.repeat >= 1 &&
      item.repeat <= 100 &&
      (if ["appear", "disappear", "mediaPlay", "mediaPause", "mediaStop"].contains(
          item.kind,
        ) {
        item.duration == 1 && item.repeat == 1
      } else {
        item.duration >= 100 && item.duration <= 60000
      }) else {
      @failure.reject("invalid-operation", "Unknown object animation")
    }
    guard item.params.all(value => {
        !value.is_nan() && !value.is_inf() && value == value.round()
      }) &&
      (match item.kind {
        "scale" =>
          item.params.length() == 2 && item.params.all(v => v >= 1 && v <= 1000)
        "rotate" => item.params.length() == 1 && item.params[0].abs() <= 3600
        "move" =>
          if item.path is Some(_) {
            item.params.is_empty()
          } else {
            item.params.length() == 2 && item.params.all(v => v.abs() <= 14400)
          }
        "flyIn" | "flyOut" =>
          item.params.length() == 1 &&
          [1.0, 2, 3, 4, 6, 8, 9, 12].contains(item.params[0])
        _ => item.params.is_empty()
      }) else {
      @failure.reject("invalid-operation", "Invalid animation parameters")
    }
    guard slide.objects.iter().find_first(object => object.id == item.object)
      is Some(object) &&
      object.parent.is_empty() &&
      object.source.tree.part == slide.tree.part &&
      ["shape", "image"].contains(object.kind) &&
      object.geometry is Some(_) &&
      object.diagnostic.is_empty() else {
      @failure.reject(
        "protected-content", "Animation requires a local shape or picture",
      )
    }
    if item.kind.has_prefix("media") {
      guard object.media is Some(media) &&
        media.reason.is_empty() &&
        object.image is Some(_) else {
        @failure.reject(
          "protected-content", "Media animation requires playable embedded media",
        )
      }
    }
  }
  let intervals : Map[String, Array[(Int32, Int32)]] = Map([])
  let mut base = 0
  let mut end = 0
  for index, item in items {
    if index == 0 || item.trigger == "click" {
      intervals.clear()
      base = 0
      end = 0
    } else if item.trigger == "after" {
      base = end
    }
    let start = base + item.delay
    let finish = start + item.duration * item.repeat
    let channels = if item.kind.has_prefix("media") {
      []
    } else if ["flyIn", "flyOut"].contains(item.kind) {
      ["move", "visibility"]
    } else if ["scale", "rotate", "move"].contains(item.kind) {
      [item.kind]
    } else {
      ["visibility"]
    }
    for property in channels {
      let channel = item.object + ":" + property
      let previous = intervals.get(channel).unwrap_or([])
      guard !previous.any(pair => start < pair.1 && finish > pair.0) else {
        @failure.reject(
          "protected-content", "These effects overlap on the same object property. Choose After previous or increase the delay.",
        )
      }
      previous.push((start, finish))
      intervals[channel] = previous
    }
    end = end.max(finish)
  }
}

///|
fn Session::read_animations(
  self : Session,
  slide : Slide,
  playback~ : Bool = false,
) -> Array[SlideAnimation] raise @failure.Failure {
  let tree = slide.tree
  guard animation_root(tree, playback~) is Some(children) else { return [] }
  let media = read_media_nodes(tree)
  for id, (kind, _) in media {
    guard slide.objects
      .iter()
      .find_first(object => {
        object.id == id &&
        object.media.map(value => value.kind == kind).unwrap_or(false)
      })
      is Some(_) else {
      @failure.reject(
        "protected-content", "Media timeline target is unavailable or has a different kind",
      )
    }
  }
  let sequences = tree.all(children.id, "seq", uri=presentation_uri)
  let main = if playback {
    sequences.filter(sequence => {
      animation_child(tree, sequence, "cTn").attribute("nodeType") !=
      Some("interactiveSeq")
    })
  } else {
    sequences
  }
  guard main.length() <= 1 else {
    @failure.reject(
      "protected-content", "Multiple animation timelines require playback support",
    )
  }
  guard main is [seq] else { return [] }
  animation_check(tree, seq, "seq", ["concurrent", "nextAc"], [
    "cTn", "prevCondLst", "nextCondLst",
  ])
  guard flag(seq, "concurrent") else {
    @failure.reject(
      "protected-content", "Sequential animation containers are protected",
    )
  }
  animation_value(seq, "nextAc", "seek")
  for (name, event) in [("prevCondLst", "onPrev"), ("nextCondLst", "onNext")] {
    if tree.one(seq.id, name, uri=presentation_uri) is Some(conditions) {
      animation_check(tree, conditions, name, [], ["cond"])
      let condition = animation_child(tree, conditions, "cond")
      animation_check(tree, condition, "cond", ["evt", "delay"], ["tgtEl"])
      animation_value(condition, "evt", event)
      animation_value(condition, "delay", "0")
      let target = animation_child(tree, condition, "tgtEl")
      animation_check(tree, target, "tgtEl", [], ["sldTgt"])
      if tree.one(target.id, "sldTgt", uri=presentation_uri) is Some(node) {
        animation_check(tree, node, "sldTgt", [], [])
      }
    }
  }
  let main = animation_child(tree, seq, "cTn")
  animation_check(tree, main, "cTn", ["id", "dur", "nodeType"], ["childTnLst"])
  animation_value(main, "dur", "indefinite")
  animation_value(main, "nodeType", "mainSeq")
  let effects = animation_child(tree, main, "childTnLst")
  animation_check(tree, effects, "childTnLst", [], ["par"])
  let result : Array[SlideAnimation] = []
  for group in tree.children.get(effects.id).unwrap_or([]) {
    let first = animation_container(tree, group)
    let automatic = animation_automatic(tree, first, main)
    let first_children = animation_child(tree, first, "childTnLst")
    let mut offset = 0
    for group_index, block in tree.children.get(first_children.id).unwrap_or([]) {
      let second = animation_container(tree, block)
      guard number(animation_delay(tree, second), 0, 1000000000).to_int() ==
        offset else {
        @failure.reject(
          "protected-content", "Unsupported animation group delay",
        )
      }
      let children = animation_child(tree, second, "childTnLst")
      let mut span = 0
      for effect_index, node in tree.children.get(children.id).unwrap_or([]) {
        let item = read_animation_effect(tree, node, self.width, self.height)
        let expected = if effect_index > 0 {
          "with"
        } else if group_index > 0 {
          "after"
        } else if automatic {
          item.trigger
        } else {
          "click"
        }
        guard item.trigger == expected &&
          (
            !automatic ||
            (result.is_empty() && item.trigger != "click") ||
            group_index > 0 ||
            effect_index > 0
          ) else {
          @failure.reject(
            "protected-content", "Conflicting animation trigger tree",
          )
        }
        result.push(item)
        guard result.length() <= SlideAnimationCount else {
          @failure.reject("limit-exceeded", "Slide animations exceed 128")
        }
        span = span.max(item.delay + item.duration * item.repeat)
      }
      offset += span
    }
  }
  validate_animations(slide, result)
  result
}
