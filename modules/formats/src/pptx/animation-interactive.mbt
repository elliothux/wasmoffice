///|
priv struct InteractiveSequence {
  targets : Set[String]
  delay : Double
  first : Int32
  offsets : Array[Double]
  span : Double
  restart : String
}

///|
fn read_native_fade(
  tree : Tree,
  effect : @xml.Node,
  children : @xml.Node,
  anim : @xml.Node,
  trigger : String,
  entrance : Bool,
) -> SlideAnimation raise @failure.Failure {
  animation_check(tree, anim, "animEffect", ["transition", "filter"], ["cBhvr"])
  animation_value(anim, "filter", "fade")
  animation_value(anim, "transition", if entrance { "in" } else { "out" })
  let (target, duration) = animation_behavior(
    tree,
    animation_child(tree, anim, "cBhvr"),
    None,
  )
  guard tree.children
    .get(children.id)
    .unwrap_or([])
    .all(node => ["set", "animEffect"].contains(node.name)) else {
    @failure.reject("protected-content", "Extended native fade behavior")
  }
  if tree.one(children.id, "set", uri=presentation_uri) is Some(set) {
    guard entrance && animation_visibility(tree, set, true) == target else {
      @failure.reject("protected-content", "Mixed native fade targets")
    }
  }
  let repeat = number(
    effect.attribute("repeatCount").unwrap_or("1000"),
    1000,
    100000,
  ).to_int()
  guard repeat % 1000 == 0 else {
    @failure.reject("protected-content", "Fractional native fade repetition")
  }
  {
    object: target,
    kind: if entrance {
      "fadeIn"
    } else {
      "fadeOut"
    },
    trigger,
    params: [],
    path: None,
    duration,
    repeat: repeat / 1000,
    delay: number(animation_delay(tree, effect), 0, 60000).to_int(),
  }
}

///|
fn interactive_conditions(
  tree : Tree,
  node : @xml.Node,
  name : String,
) -> Array[(String, Double)] raise @failure.Failure {
  animation_check(tree, node, name, [], ["cond"])
  let nodes = tree.children.get(node.id).unwrap_or([])
  guard !nodes.is_empty() && nodes.length() <= 16 else {
    @failure.reject(
      "limit-exceeded", "Interactive sequence condition list exceeds bounds",
    )
  }
  nodes.map(condition => {
    animation_check(tree, condition, "cond", ["evt", "delay"], ["tgtEl"])
    animation_value(condition, "evt", "onClick")
    let element = animation_child(tree, condition, "tgtEl")
    animation_check(tree, element, "tgtEl", [], ["spTgt"])
    let object = animation_child(tree, element, "spTgt")
    animation_check(tree, object, "spTgt", ["spid"], [])
    let identity = source_identity(object.attribute("spid").unwrap_or(""))
    (
      tree.part + "#" + identity,
      number(condition.attribute("delay").unwrap_or("0"), 0, 60000),
    )
  })
}

///|
fn Session::read_interactive_sequence(
  self : Session,
  slide : Slide,
  sequence : @xml.Node,
  clock : @xml.Node,
  effects : Array[SlideAnimation],
) -> InteractiveSequence raise @failure.Failure {
  let tree = slide.tree
  animation_check(tree, sequence, "seq", ["concurrent", "nextAc"], [
    "cTn", "nextCondLst",
  ])
  animation_check(
    tree,
    clock,
    "cTn",
    ["id", "restart", "fill", "nodeType", "evtFilter", "dur"],
    ["stCondLst", "endSync", "childTnLst"],
  )
  let restart = clock.attribute("restart").unwrap_or("always")
  guard ["always", "whenNotActive", "never"].contains(restart) &&
    [None, Some("cancelBubble")].contains(clock.attribute("evtFilter")) &&
    [None, Some("hold")].contains(clock.attribute("fill")) &&
    [None, Some("indefinite")].contains(clock.attribute("dur")) else {
    @failure.reject(
      "protected-content", "Unsupported interactive sequence timing",
    )
  }
  let sources = interactive_conditions(
    tree,
    animation_child(tree, clock, "stCondLst"),
    "stCondLst",
  )
  let delay = sources[0].1
  let targets : Set[String] = Set([])
  for (id, offset) in sources {
    guard offset == delay &&
      slide.objects.any(object => {
        object.id == id && object.geometry is Some(_) && !object.hidden
      }) else {
      @failure.reject(
        "protected-content", "Interactive sequence requires an available object and shared delay",
      )
    }
    targets.insert(id)
  }
  if tree.one(sequence.id, "nextCondLst", uri=presentation_uri) is Some(next) {
    guard interactive_conditions(tree, next, "nextCondLst") == sources else {
      @failure.reject(
        "protected-content", "Interactive sequence uses a separate advance condition",
      )
    }
  }
  if tree.one(clock.id, "endSync", uri=presentation_uri) is Some(sync) {
    animation_check(tree, sync, "endSync", ["evt", "delay"], ["rtn"])
    animation_value(sync, "evt", "end")
    animation_value(sync, "delay", "0")
    let runtime = animation_child(tree, sync, "rtn")
    animation_check(tree, runtime, "rtn", ["val"], [])
    animation_value(runtime, "val", "all")
  }
  let first = effects.length()
  let offsets : Array[Double] = []
  let span = self.interactive_effects(
    slide,
    animation_child(tree, clock, "childTnLst"),
    0,
    0,
    effects,
    offsets,
  )
  let items = effects[first:].to_owned()
  guard !items.is_empty() && !items.any(item => item.kind.has_prefix("media")) else {
    @failure.reject(
      "protected-content", "Interactive sequence requires supported shape effects",
    )
  }
  validate_animations(slide, items)
  { targets, delay, first, offsets, span, restart, }
}

///|
fn Session::interactive_effects(
  self : Session,
  slide : Slide,
  list : @xml.Node,
  offset : Double,
  depth : Int32,
  effects : Array[SlideAnimation],
  offsets : Array[Double],
) -> Double raise @failure.Failure {
  guard depth <= 12 else {
    @failure.reject("limit-exceeded", "Interactive timing tree is too deep")
  }
  let tree = slide.tree
  animation_check(tree, list, "childTnLst", [], ["par"])
  let mut end = offset
  for node in tree.children.get(list.id).unwrap_or([]) {
    let clock = animation_child(tree, node, "cTn")
    if clock.attribute("presetClass") is Some(_) {
      guard effects.length() < SlideAnimationCount else {
        @failure.reject("limit-exceeded", "Slide animations exceed 128")
      }
      let item = read_animation_effect(tree, node, self.width, self.height)
      let at = offset + item.delay.to_double()
      effects.push(item)
      offsets.push(at)
      end = end.max(at + item.span())
    } else {
      let clock = animation_container(tree, node)
      let at = offset + number(animation_delay(tree, clock), 0, 60000)
      let children = animation_child(tree, clock, "childTnLst")
      end = end.max(
        self.interactive_effects(
          slide,
          children,
          at,
          depth + 1,
          effects,
          offsets,
        ),
      )
    }
  }
  end
}

///|
fn Session::read_show_interactions(
  self : Session,
  slide : Slide,
  items : Array[SlideAnimation],
) -> Array[InteractiveSequence] raise @failure.Failure {
  let tree = slide.tree
  guard animation_root(tree, playback=true) is Some(root) else { return [] }
  let result : Array[InteractiveSequence] = []
  for sequence in tree.all(root.id, "seq", uri=presentation_uri) {
    let clock = animation_child(tree, sequence, "cTn")
    if clock.attribute("nodeType") == Some("interactiveSeq") {
      result.push(self.read_interactive_sequence(slide, sequence, clock, items))
    }
  }
  result
}
