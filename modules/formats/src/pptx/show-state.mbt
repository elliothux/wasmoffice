///|
priv struct ShowState {
  scene : Double
  index : Int32
  route : Array[Int32]
  position : Int32
  custom : String?
  last_view : (Array[Int32], Int32, String?)?
  cycling : Bool
  from : Int32?
  effect : SlideTransition?
  time : Double
  elapsed : Double
  paused : Bool
  rehearsal : Rehearsal?
  advance : SlideAdvance
  settled : Double
  animations : Array[SlideAnimation]
  animations_skipped : Bool
  main_count : Int32
  interactive : Array[InteractiveSequence]
  interactive_starts : Map[Int32, Double]
  flights : Array[(Double, Double)]
  motions : Array[MotionPath?]
  morph_pairs : Map[String, Object]
  starts : Array[Double]
  finished : Int32
  step : Int32
  ready : Double
  leaving : Map[String, ShowObject]
  ink : Map[Int32, Array[ShowInkStroke]]
  ink_strokes : Int32
  ink_points : Int32
  ink_draft : ShowInkStroke?
  media : Map[String, ShowMediaPlayback]
  media_cues : Map[Int32, Bool]
}

///|
priv struct ShowObject {
  opacity : Double
  x : Double
  y : Double
  sx : Double
  sy : Double
  rotation : Double
}

///|
fn ShowObject::initial() -> ShowObject {
  { opacity: 1, x: 0, y: 0, sx: 1, sy: 1, rotation: 0, }
}

///|
priv struct ShowDrawing {
  id : Int32
  previous : (Int32, ShowState)?
  frame : ShowState
  key : String
  regions : Array[@layout.DrawingRegion]
  parts : Array[Array[(String, Array[@layout.DrawCommand])]]
  images : Array[String]
  texts : Array[TextGeometry]
  links : Array[ShowLink]
  diagnostics : Array[String]
}

///|
fn show_time(value : Double) -> Unit raise @failure.Failure {
  guard !value.is_nan() && !value.is_inf() && value >= 0 && value <= 1000000000 else {
    @failure.reject("invalid-operation", "Invalid slideshow time")
  }
}

///|
fn ShowState::advance(
  self : ShowState,
  time : Double,
) -> ShowState raise @failure.Failure {
  show_time(time)
  guard time >= self.time else {
    @failure.reject("invalid-operation", "Slideshow time cannot move backwards")
  }
  let elapsed = self.elapsed +
    (if self.paused { 0.0 } else { time - self.time })
  if self.effect is Some(effect) && elapsed >= effect.duration.to_double() {
    { ..self, time, elapsed, effect: None, from: None, }
  } else {
    { ..self, time, elapsed, }
  }
}

///|
#derive(ToJson)
priv struct ShowInkQuery {
  strokes : Int32
  points : Int32
  drawing : Bool
}

///|
#derive(ToJson)
priv struct ShowQuery {
  active : Bool
  external : Json
  revision : Int32
  slide : Json
  index : Int32
  order : Array[String]
  position : Int32
  custom : Json
  count : Int32
  text : String
  paused : Bool
  rehearsing : Bool
  rehearsalMs : Int32
  media : Array[ShowMediaQuery]
  step : Int32
  steps : Int32
  animationsSkipped : Bool
  ink : ShowInkQuery
  nextSlide : Json
  notes : NotesQuery
}

///|
fn Session::show_state(
  self : Session,
  show : ShowState?,
  external~ : String? = None,
) -> Json raise @failure.Failure {
  let result : ShowQuery = if show is Some(show) {
    let slide = self.slides[show.index]
    let hidden = show.hidden_objects()
    let text = slide.objects
      .filter(object => !object.hidden && !hidden.contains(object.id))
      .map(object => object.text())
      .join("\n")
    guard text.length() <= 1048576 else {
      @failure.reject("limit-exceeded", "Slideshow text exceeds budget")
    }
    {
      active: true,
      external: nullable_json(external),
      revision: self.revision,
      slide: Json(slide.tree.part),
      index: show.index,
      order: show.route.map(index => self.slides[index].tree.part),
      position: show.position,
      custom: nullable_json(show.custom),
      count: self.slides.length(),
      text,
      paused: show.paused,
      rehearsing: show.rehearsal is Some(_),
      rehearsalMs: show.rehearsal.map(v => v.duration(show)).unwrap_or(0),
      media: self.show_media_query(show),
      step: show.step,
      steps: show.main_count,
      animationsSkipped: show.animations_skipped,
      ink: {
        strokes: show.ink.get(show.index).unwrap_or([]).length(),
        points: show.ink
        .get(show.index)
        .unwrap_or([])
        .fold(init=0, (sum, stroke) => sum + stroke.points.length()) +
        show.ink_draft.map(stroke => stroke.points.length()).unwrap_or(0),
        drawing: show.ink_draft is Some(_),
      },
      nextSlide: nullable_json(
        self
        .show_neighbor(show, true)
        .map(i => self.slides[show.route[i]].tree.part),
      ),
      notes: self.notes_query(slide.tree.part, require_source=true),
    }
  } else {
    {
      active: false,
      external: Json::null(),
      revision: self.revision,
      slide: Json::null(),
      index: -1,
      order: [],
      position: -1,
      custom: Json::null(),
      count: self.slides.length(),
      text: "",
      paused: false,
      rehearsing: false,
      rehearsalMs: 0,
      media: [],
      step: 0,
      steps: 0,
      animationsSkipped: false,
      ink: { strokes: 0, points: 0, drawing: false, },
      nextSlide: Json::null(),
      notes: { text: "", reason: "", },
    }
  }
  ToJson::to_json(result)
}

///|
fn Session::show_scene(
  self : Session,
  route : Array[Int32],
  position : Int32,
  custom : String?,
  from : Int32?,
  time : Double,
  animated : Bool,
  leaving~ : Map[String, ShowObject] = Map([]),
  last_view~ : (Array[Int32], Int32, String?)? = None,
  rehearse~ : Bool = false,
  reverse~ : Bool = false,
) -> ShowState raise @failure.Failure {
  let index = route[position]
  let transition = if animated {
    read_slide_transition(self.slides[index].tree)
  } else if reverse && from is Some(previous) {
    read_slide_transition(self.slides[previous].tree).filter(value => {
      morph_option(value.kind) is Some(_)
    })
  } else {
    None
  }
  let effect = match transition {
    Some(value) if value.kind != "none" &&
      (morph_option(value.kind) is None || from is Some(_)) => Some(value)
    _ => None
  }
  let advance = read_slide_advance(self.slides[index].tree)
  let settings = self.read_show_settings()
  let rehearsal = self.rehearsal_for_scene(rehearse, time)
  let (animations, main_count, interactive, animations_skipped) = if settings.animations {
    self.read_animation_playback(self.slides[index])
  } else {
    ([], 0, [], false)
  }
  let show : ShowState = {
    scene: time,
    index,
    route,
    position,
    custom,
    last_view,
    cycling: settings.cycling,
    from: if effect is Some(_) {
      from
    } else {
      None
    },
    effect,
    time,
    elapsed: 0,
    paused: false,
    rehearsal,
    advance: if settings.timings && rehearsal is None {
      advance
    } else {
      { ..advance, after: None, }
    },
    settled: effect.map(v => v.duration.to_double()).unwrap_or(0),
    animations,
    animations_skipped,
    main_count,
    interactive,
    interactive_starts: Map([]),
    flights: self.flight_offsets(self.slides[index], animations),
    motions: animations.map(item => {
      item.path.map(path => parse_motion_path(path, self.width, self.height))
    }),
    morph_pairs: if from is Some(from) &&
      effect.bind(v => morph_option(v.kind)) is Some(_) {
      morph_match(self.slides[from], self.slides[index])
    } else {
      Map([])
    },
    starts: [],
    finished: 0,
    step: 0,
    ready: 0,
    leaving: if effect is Some(_) {
      leaving
    } else {
      Map([])
    },
    ink: self.showing.map(show => show.ink).unwrap_or(Map([])),
    ink_strokes: self.showing.map(show => show.ink_strokes).unwrap_or(0),
    ink_points: self.showing.map(show => show.ink_points).unwrap_or(0),
    ink_draft: None,
    media: Map([]),
    media_cues: Map([]),
  }
  if main_count > 0 && show.animations[0].trigger != "click" {
    show.schedule_animations(show.settled)
  } else {
    show
  }
}

///|
fn Session::show_region(
  self : Session,
  show : ShowState,
  regions : Array[@layout.DrawingRegion],
) -> @layout.DrawingRegion {
  let current = regions[0]
  guard show.effect is Some(effect) else { return current }
  let previous : @layout.DrawingRegion = if show.from is Some(_) {
    regions.last().unwrap()
  } else {
    {
      ..current,
      commands: [
        FillRect(
          {
            x: 0,
            y: 0,
            width: self.width,
            height: self.height,
            color: "000000",
          },
          screen_fractional=false,
        ),
      ],
    }
  }
  let progress = (show.elapsed / effect.duration.to_double()).max(0).min(1)
  if effect.kind == "fade" {
    return {
      ..current,
      commands: [..previous.commands, Layer(progress, current.commands)],
    }
  }
  let (x, y) = match effect.direction {
    "left" => (-self.width, 0.0)
    "right" => (self.width, 0.0)
    "up" => (0.0, -self.height)
    _ => (0.0, self.height)
  }
  {
    ..current,
    commands: [
      ClipRect({ x: 0, y: 0, width: self.width, height: self.height, }),
      Transform({
        ..@layout.Matrix::identity(),
        e: x * progress,
        f: y * progress,
      }),
      ..previous.commands,
      Restore,
      Transform({
        ..@layout.Matrix::identity(),
        e: x * (progress - 1),
        f: y * (progress - 1),
      }),
      ..current.commands,
      Restore,
      Restore,
    ],
  }
}
