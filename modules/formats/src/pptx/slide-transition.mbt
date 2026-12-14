///|
#derive(Eq, ToJson)
pub(all) struct SlideTransition {
  kind : String
  duration : Int32
  direction : String
}

///|
pub extend SlideTransition with Eq::{equal, not_equal}

///|
pub extend SlideTransition with ToJson::{to_json}

///|
fn SlideTransition::validate(
  self : SlideTransition,
) -> Unit raise @failure.Failure {
  guard (
      ["none", "fade", "push"].contains(self.kind) ||
      morph_option(self.kind) is Some(_)
    ) &&
    ["left", "right", "up", "down"].contains(self.direction) &&
    (if self.kind == "none" {
      self.duration == 0
    } else {
      self.duration >= 100 && self.duration <= 60000
    }) &&
    (self.kind == "push" || self.direction == "left") else {
    @failure.reject("invalid-operation", "Invalid slide transition")
  }
}

///|
const MorphUri : String = "http://schemas.microsoft.com/office/powerpoint/2015/09/main"

///|
const TransitionMarkupUri : String = "http://schemas.openxmlformats.org/markup-compatibility/2006"

///|
fn morph_option(kind : String) -> String? {
  match kind {
    "morph" => Some("byObject")
    "morphWords" => Some("byWord")
    "morphCharacters" => Some("byChar")
    _ => None
  }
}

///|
priv struct TransitionSource {
  wrapper : @xml.Node
  primary : @xml.Node
  fallback : @xml.Node?
}

///|
fn transition_source(tree : Tree) -> TransitionSource? raise @failure.Failure {
  let root = tree.root("sld")
  let mut result = tree
    .one(root.id, "transition", uri=presentation_uri)
    .map(node => {
      let source : TransitionSource = {
        wrapper: node,
        primary: node,
        fallback: None,
      }
      source
    })
  for wrapper in tree.all(root.id, "AlternateContent", uri=TransitionMarkupUri) {
    let branches = tree.children.get(wrapper.id).unwrap_or([])
    let candidates = branches.filter(branch => {
      branch.uri == TransitionMarkupUri &&
      branch.name == "Choice" &&
      tree
      .all(branch.id, "transition", uri=presentation_uri)
      .any(node => !tree.all(node.id, "morph", uri=MorphUri).is_empty())
    })
    if candidates.is_empty() {
      continue
    }
    guard result is None &&
      candidates is [choice] &&
      branches is [first, fallback] &&
      first.id == choice.id &&
      choice.attributes is [{ uri: "", name: "Requires", value, .. }] &&
      tree.namespace_uri(choice.id, value) == Some(MorphUri) &&
      fallback.uri == TransitionMarkupUri &&
      fallback.name == "Fallback" &&
      fallback.attributes.is_empty() &&
      wrapper.attributes.is_empty() &&
      wrapper.text.trim().is_empty() &&
      choice.text.trim().is_empty() &&
      fallback.text.trim().is_empty() &&
      tree.children.get(choice.id) is Some([primary]) &&
      tree.children.get(fallback.id) is Some([secondary]) &&
      primary.uri == presentation_uri &&
      primary.name == "transition" &&
      secondary.uri == presentation_uri &&
      secondary.name == "transition" else {
      @failure.reject(
        "protected-content", "Unsupported Morph compatibility branches",
      )
    }
    let xml = tree.document.source()[wrapper.start:wrapper.end]
    guard !xml.contains("<!--") && !xml.contains("<?") else {
      @failure.reject(
        "protected-content", "Opaque Morph transition is protected",
      )
    }
    result = Some({ wrapper, primary, fallback: Some(secondary), })
  }
  result
}

///|
fn read_slide_transition(
  tree : Tree,
) -> SlideTransition? raise @failure.Failure {
  let p14 = "http://schemas.microsoft.com/office/powerpoint/2010/main"
  guard transition_source(tree) is Some(source) else { return None }
  let node = source.primary
  let source = tree.document.source()[node.start:node.end]
  guard !source.contains("<!--") &&
    !source.contains("<?") &&
    node.text.trim().is_empty() &&
    node.attributes.all(a => {
      (a.uri.is_empty() && ["spd", "advClick", "advTm"].contains(a.name)) ||
      (a.uri == p14 && a.name == "dur")
    }) else {
    @failure.reject(
      "protected-content", "Extended slide transitions are protected",
    )
  }
  ignore(read_slide_advance(tree))
  let children = tree.children.get(node.id).unwrap_or([])
  if children.is_empty() {
    return None
  }
  guard children is [effect] &&
    effect.text.trim().is_empty() &&
    tree.children.get(effect.id).unwrap_or([]).is_empty() else {
    @failure.reject("protected-content", "Unsupported slide transition effect")
  }
  let kind = if effect.uri == MorphUri && effect.name == "morph" {
    guard effect.attributes is [{ uri: "", name: "option", value, .. }] else {
      @failure.reject("protected-content", "Unsupported Morph attributes")
    }
    match value {
      "byObject" => "morph"
      "byWord" => "morphWords"
      "byChar" => "morphCharacters"
      _ => @failure.reject("protected-content", "Unsupported Morph option")
    }
  } else {
    guard effect.uri == presentation_uri &&
      ["cut", "fade", "push"].contains(effect.name) &&
      effect.attributes.all(a => {
        a.uri.is_empty() &&
        (if effect.name == "push" {
          a.name == "dir"
        } else {
          a.name == "thruBlk"
        })
      }) &&
      (effect.name == "push" || !flag(effect, "thruBlk")) else {
      @failure.reject(
        "protected-content", "Unsupported slide transition effect",
      )
    }
    if effect.name == "cut" {
      "none"
    } else {
      effect.name
    }
  }
  let speed = node.attribute("spd").unwrap_or("fast")
  guard ["fast", "med", "slow"].contains(speed) else {
    @failure.reject("malformed-pptx", "Invalid transition speed")
  }
  let direction = match effect.attribute("dir").unwrap_or("l") {
    "l" => "left"
    "r" => "right"
    "u" => "up"
    "d" => "down"
    _ =>
      @failure.reject("protected-content", "Unsupported transition direction")
  }
  let value : SlideTransition = {
    kind,
    duration: if effect.name == "cut" {
      0
    } else {
      let duration = number(
        node
        .attribute("dur", uri=p14)
        .unwrap_or(
          if speed == "med" {
            "750"
          } else if speed == "slow" {
            "1000"
          } else {
            "500"
          },
        ),
        100,
        60000,
      )
      guard duration == duration.floor() else {
        @failure.reject(
          "malformed-pptx", "Transition duration must be whole milliseconds",
        )
      }
      duration.to_int()
    },
    direction: if effect.name == "push" {
      direction
    } else {
      "left"
    },
  }
  value.validate()
  Some(value)
}

///|
priv struct QueryTransition {
  value : SlideTransition?
  advance : SlideAdvance
  reason : String
}

///|
impl ToJson for QueryTransition with fn to_json(self) {
  {
    "value": nullable_json(self.value),
    "advance": self.advance.json(),
    "reason": self.reason,
  }
}

///|
fn Session::transition_query(self : Session, slide : Slide) -> QueryTransition {
  {
    value: read_slide_transition(slide.tree),
    advance: read_slide_advance(slide.tree),
    reason: self.slide_visibility_reason(),
  } catch {
    @failure.Failure(message~, ..) =>
      { value: None, advance: { click: true, after: None, }, reason: message, }
  }
}

///|
fn Session::set_transition(
  self : Session,
  index : Int32,
  value : SlideTransition?,
) -> Json raise @failure.Failure {
  if value is Some(v) {
    v.validate()
  }
  let original = self.slides[index]
  let tree = original.tree
  let previous = read_slide_transition(tree)
  if previous == value {
    return self.query()
  }
  self.write_transition(index, value, read_slide_advance(tree))
}

///|
fn Session::write_transition(
  self : Session,
  index : Int32,
  value : SlideTransition?,
  advance : SlideAdvance,
) -> Json raise @failure.Failure {
  let original = self.slides[index]
  let tree = original.tree
  let timing = "advClick=\"\{if advance.click { 1 } else { 0 }}\"" +
    advance.after.map(v => " advTm=\"\{v}\"").unwrap_or("")
  let markup = value
    .map(v => {
      if morph_option(v.kind) is Some(option) {
        return "<mc:AlternateContent xmlns:mc=\"\{TransitionMarkupUri}\" xmlns:p159=\"\{MorphUri}\" xmlns:od=\"\{presentation_uri}\" xmlns:p14=\"\{creation_uri}\"><mc:Choice Requires=\"p159\"><od:transition p14:dur=\"\{v.duration}\" \{timing}><p159:morph option=\"\{option}\"/></od:transition></mc:Choice><mc:Fallback><od:transition \{timing}><od:fade/></od:transition></mc:Fallback></mc:AlternateContent>"
      }
      let effect = if v.kind == "push" {
        "<od:push dir=\"\{v.direction[:1]}\"/>"
      } else if v.kind == "fade" {
        "<od:fade/>"
      } else {
        "<od:cut/>"
      }
      "<od:transition xmlns:od=\"\{presentation_uri}\" xmlns:p14=\"http://schemas.microsoft.com/office/powerpoint/2010/main\" p14:dur=\"\{v.duration}\" \{timing}>\{effect}</od:transition>"
    })
    .unwrap_or(
      if advance.click && advance.after is None {
        ""
      } else {
        "<od:transition xmlns:od=\"\{presentation_uri}\" \{timing}/>"
      },
    )
  let root = tree.root("sld")
  let change : @xml.SourceChange = if transition_source(tree) is Some(source) {
    let node = source.wrapper
    {
      node: root.id,
      offset: node.start - root.start,
      length: node.end - node.start,
      xml: markup,
    }
  } else {
    let following = tree.children
      .get(root.id)
      .unwrap_or([])
      .iter()
      .find_first(node => {
        node.uri == presentation_uri && ["timing", "extLst"].contains(node.name)
      })
    if following is Some(node) {
      {
        node: root.id,
        offset: node.start - root.start,
        length: 0,
        xml: markup,
      }
    } else {
      insertion(root, markup)
    }
  }
  let (candidate, edit) = self.prepare(original, [change])
  self.commit(candidate, edit, self.selection)
  self.query()
}
