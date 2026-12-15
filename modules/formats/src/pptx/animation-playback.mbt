///|
priv struct AnimationPlayback {
  mut skipped : Bool
}

///|
fn[T] read_playable_animation(
  playback : AnimationPlayback?,
  read : () -> T raise @failure.Failure,
) -> T? raise @failure.Failure {
  Some(read()) catch {
    @failure.Failure(code="protected-content", ..) as error =>
      if playback is Some(playback) {
        playback.skipped = true
        None
      } else {
        raise error
      }
    error => raise error
  }
}

///|
fn Session::read_animation_playback(
  self : Session,
  slide : Slide,
) -> (Array[SlideAnimation], Int32, Array[InteractiveSequence], Bool) raise @failure.Failure {
  let tree = slide.tree
  let playback = { skipped: false, }
  validate_animation_media(slide)
  guard read_playable_animation(Some(playback), () => {
      animation_root(tree, playback=true)
    })
    is Some(Some(root)) else {
    return ([], 0, [], playback.skipped)
  }
  let main : Array[@xml.Node] = []
  let interactive : Array[(@xml.Node, @xml.Node)] = []
  for sequence in tree.all(root.id, "seq", uri=presentation_uri) {
    let clock = animation_child(tree, sequence, "cTn")
    if clock.attribute("nodeType") == Some("interactiveSeq") {
      interactive.push((sequence, clock))
    } else {
      main.push(sequence)
    }
  }
  let animations = read_playable_animation(Some(playback), () => {
    self.read_main_sequence(slide, main, Some(playback))
  }).unwrap_or([])
  let main_count = animations.length()
  let interactions : Array[InteractiveSequence] = []
  for (sequence, clock) in interactive {
    let effects : Array[SlideAnimation] = []
    if read_playable_animation(Some(playback), () => {
        self.read_interactive_sequence(slide, sequence, clock, effects)
      })
      is Some(interaction) {
      guard animations.length() + effects.length() <= SlideAnimationCount else {
        @failure.reject("limit-exceeded", "Slide animations exceed 128")
      }
      interactions.push({ ..interaction, first: animations.length(), })
      animations.append(effects)
    }
  }
  (animations, main_count, interactions, playback.skipped)
}
