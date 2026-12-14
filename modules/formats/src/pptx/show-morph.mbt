///|
priv struct MorphEntry {
  object : Object
  named : String?
  creation : String?
  signature : String
}

///|
fn Object::morph_creation(self : Object) -> String? {
  let tree = self.source.tree
  for properties in tree.children.get(self.source.node.id).unwrap_or([]) {
    if properties.uri != presentation_uri || !properties.name.has_prefix("nv") {
      continue
    }
    if tree.all(properties.id, "cNvPr", uri=presentation_uri) is [identity] &&
      tree.all(identity.id, "extLst", uri=drawing_uri) is [list] {
      for extension in tree.children.get(list.id).unwrap_or([]) {
        if tree.object_identity_extension(extension) &&
          tree.children[extension.id] is [child] &&
          child.name == "creationId" {
          return child.attribute("id").map(id => id.to_upper())
        }
      }
    }
  }
  None
}

///|
fn morph_entries(slide : Slide) -> Array[MorphEntry] {
  let groups : Map[String, String] = Map([])
  let counts : Map[String, Int32] = Map([])
  let entries : Array[MorphEntry] = []
  for object in slide.objects {
    let scope = groups.get(object.parent).unwrap_or("")
    if object.kind == "group" {
      let rank = counts.get(scope).unwrap_or(0)
      counts[scope] = rank + 1
      groups[object.id] = if object.name.has_prefix("!!") {
        Json::array([Json(scope), Json(object.name)]).stringify()
      } else {
        Json::array([Json(scope), Json(rank)]).stringify()
      }
    } else if !object.hidden && object.geometry is Some(_) {
      let text = object.text().trim().to_owned().to_lower()
      entries.push({
        object,
        named: if object.name.has_prefix("!!") && object.name.length() > 2 {
          Some(object.name)
        } else {
          None
        },
        creation: object.morph_creation(),
        signature: Json::array([Json(scope), Json(object.kind), Json(text)]).stringify(),
      })
    }
  }
  entries
}

///|
fn morph_match(previous : Slide, current : Slide) -> Map[String, Object] {
  let source = morph_entries(previous)
  let target = morph_entries(current)
  let pairs : Map[String, Object] = Map([])
  let used : Set[String] = Set([])
  for priority in 0..<3 {
    let key = fn(entry : MorphEntry) {
      match priority {
        0 => entry.named
        1 => entry.creation
        _ => if entry.named is None { Some(entry.signature) } else { None }
      }
    }
    let buckets : Map[String, Array[Object]] = Map([])
    let offsets : Map[String, Int32] = Map([])
    for entry in source {
      if !used.contains(entry.object.id) && key(entry) is Some(identity) {
        let bucket = buckets.get(identity).unwrap_or([])
        bucket.push(entry.object)
        buckets[identity] = bucket
      }
    }
    for entry in target {
      if !pairs.contains(entry.object.id) &&
        key(entry) is Some(identity) &&
        buckets.get(identity) is Some(bucket) {
        let offset = offsets.get(identity).unwrap_or(0)
        if bucket.get(offset) is Some(object) {
          pairs[entry.object.id] = object
          used.insert(object.id)
          offsets[identity] = offset + 1
        }
      }
    }
  }
  pairs
}

///|
fn morph_lerp(start : Double, end : Double, t : Double) -> Double {
  start + (end - start) * t
}

///|
fn morph_box(geometry : Geometry) -> @layout.Matrix {
  geometry.matrix.then({
    a: if geometry.width > 0 {
      geometry.width
    } else {
      1
    },
    b: 0,
    c: 0,
    d: if geometry.height > 0 {
      geometry.height
    } else {
      1
    },
    e: 0,
    f: 0,
  })
}

///|
fn morph_pose(
  source : @layout.Matrix,
  target : @layout.Matrix,
  t : Double,
) -> @layout.Matrix {
  let angle = @math.atan2(source.b, source.a)
  let difference = @math.atan2(target.b, target.a) - angle
  let turn = difference -
    2 * @math.PI * ((difference + @math.PI) / (2 * @math.PI)).floor()
  let end = angle + turn
  let a = morph_lerp(angle, end, t)
  let (cs, ss) = (@math.cos(a), @math.sin(a))
  let (c0, s0) = (@math.cos(angle), @math.sin(angle))
  let (c1, s1) = (@math.cos(end), @math.sin(end))
  let width = morph_lerp(
    source.a * c0 + source.b * s0,
    target.a * c1 + target.b * s1,
    t,
  )
  let shear = morph_lerp(
    source.c * c0 + source.d * s0,
    target.c * c1 + target.d * s1,
    t,
  )
  let height = morph_lerp(
    source.d * c0 - source.c * s0,
    target.d * c1 - target.c * s1,
    t,
  )
  let (x0, y0) = source.point(0.5, 0.5)
  let (x1, y1) = target.point(0.5, 0.5)
  let b = ss * width
  let a = cs * width
  let c = cs * shear - ss * height
  let d = ss * shear + cs * height
  {
    a,
    b,
    c,
    d,
    e: morph_lerp(x0, x1, t) - (a + c) / 2,
    f: morph_lerp(y0, y1, t) - (b + d) / 2,
  }
}

///|
fn morph_layer(
  output : Array[@layout.DrawCommand],
  content : Array[@layout.DrawCommand],
  alpha : Double,
  transform? : @layout.Matrix,
) -> Unit {
  guard alpha > 0 && content.length() >= 2 else { return }
  let frame = content[1:content.length() - 1].to_owned()
  let frame : Array[@layout.DrawCommand] = match transform {
    Some(m) => [Transform(m), ..frame, Restore]
    None => frame
  }
  if alpha == 1 {
    output.append(frame)
  } else {
    output.push(@layout.Layer(alpha, frame))
  }
}

///|
fn Session::morph_region(
  self : Session,
  show : ShowState,
  drawing : ShowDrawing,
  progress : Double,
) -> @layout.DrawingRegion {
  let current = drawing.regions[0]
  let from = show.from.unwrap()
  let previous = drawing.parts.last().unwrap()
  let old_parts = Map::from_array(previous)
  let new_objects = Map::from_array(
    self.slides[show.index].objects.map(v => (v.id, v)),
  )
  let used : Set[String] = Set([])
  let commands : Array[@layout.DrawCommand] = [
    ClipRect({ x: 0, y: 0, width: current.width, height: current.height, }),
  ]
  let t = progress * progress * (3.0 - 2.0 * progress)
  if old_parts.get("") is Some(background) {
    morph_layer(commands, background, 1)
  }
  if drawing.parts[0].get(0) is Some(("", background)) {
    morph_layer(commands, background, t)
  }
  let targets = show.animation_state()
  for (id, content) in drawing.parts[0] {
    if id.is_empty() {
      continue
    }
    let next = new_objects[id]
    let next_state = targets.get(id).unwrap_or(ShowObject::initial())
    if show.morph_pairs.get(id) is Some(old) &&
      old_parts.get(old.id) is Some(old_content) {
      used.insert(old.id)
      let old_state = show.leaving.get(old.id).unwrap_or(ShowObject::initial())
      let old_box = morph_box(old.geometry.unwrap())
      let next_box = morph_box(next.geometry.unwrap())
      let source = old_state.matrix(old).then(old_box)
      let target = next_state.matrix(next).then(next_box)
      let pose = morph_pose(source, target, t)
      let alpha = morph_lerp(old_state.opacity, next_state.opacity, t)
      if !morph_solid_paths(commands, old, next, pose, t, alpha) {
        let old_transform = old_box.inverse() catch {
          _ => @layout.Matrix::identity()
        }
        let next_transform = next_box.inverse() catch {
          _ => @layout.Matrix::identity()
        }
        if old.kind == "image" &&
          old.image == next.image &&
          old.crop == next.crop &&
          old.opacity == next.opacity {
          morph_layer(
            commands,
            content,
            alpha,
            transform=pose.then(next_transform),
          )
        } else {
          morph_layer(
            commands,
            old_content,
            (1 - t) * old_state.opacity,
            transform=pose.then(old_transform),
          )
          morph_layer(
            commands,
            content,
            t * next_state.opacity,
            transform=pose.then(next_transform),
          )
        }
      }
    } else {
      morph_layer(
        commands,
        content,
        t * next_state.opacity,
        transform=next_state.matrix(next),
      )
    }
  }
  let old_objects = Map::from_array(
    self.slides[from].objects.map(v => (v.id, v)),
  )
  for (id, content) in previous {
    if !id.is_empty() && !used.contains(id) {
      let state = show.leaving.get(id).unwrap_or(ShowObject::initial())
      morph_layer(
        commands,
        content,
        (1 - t) * state.opacity,
        transform=state.matrix(old_objects[id]),
      )
    }
  }
  commands.push(Restore)
  { ..current, commands, }
}
