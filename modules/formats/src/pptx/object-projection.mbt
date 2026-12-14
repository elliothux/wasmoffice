///|
priv struct ShapeProjection {
  lat : Double
  lon : Double
  roll : Double
  magnification : Double
  perspective : Double
  extrusion : Double
  bevel : Double
  contour : Double
  extrusion_color : String
  contour_color : String
}

///|
fn camera_angles(name : String) -> (Double, Double, Bool)? {
  match name {
    "orthographicFront" | "legacyObliqueFront" => Some((0, 0, false))
    "isometricTopUp" | "isometricOffAxis1Top" => Some((35.264, 45, false))
    "isometricTopDown" | "isometricOffAxis2Top" => Some((35.264, -45, false))
    "isometricBottomUp" | "isometricOffAxis1Bottom" =>
      Some((-35.264, 45, false))
    "isometricBottomDown" | "isometricOffAxis2Bottom" =>
      Some((-35.264, -45, false))
    "isometricLeftUp" | "isometricOffAxis1Left" => Some((25, -45, false))
    "isometricRightUp" | "isometricOffAxis2Right" => Some((25, 45, false))
    "obliqueTop" | "legacyObliqueTop" => Some((30, 0, false))
    "obliqueBottom" | "legacyObliqueBottom" => Some((-30, 0, false))
    "obliqueLeft" | "legacyObliqueLeft" => Some((0, -30, false))
    "obliqueRight" | "legacyObliqueRight" => Some((0, 30, false))
    "perspectiveFront" | "legacyPerspectiveFront" => Some((0, 0, true))
    "perspectiveAbove" | "legacyPerspectiveTop" => Some((30, 0, true))
    "perspectiveBelow" | "legacyPerspectiveBottom" => Some((-30, 0, true))
    "perspectiveLeft" | "legacyPerspectiveLeft" => Some((0, -30, true))
    "perspectiveRight" | "legacyPerspectiveRight" => Some((0, 30, true))
    "perspectiveAboveLeftFacing"
    | "perspectiveHeroicLeftFacing"
    | "perspectiveContrastingLeftFacing" => Some((24, -30, true))
    "perspectiveAboveRightFacing"
    | "perspectiveHeroicRightFacing"
    | "perspectiveContrastingRightFacing" => Some((24, 30, true))
    "perspectiveRelaxed" => Some((15, 15, true))
    "perspectiveRelaxedModerately" => Some((15, 25, true))
    _ => None
  }
}

///|
fn read_shape_projection(
  theme : Theme,
  props : Array[Ref],
  report~ : (String) -> Unit,
) -> ShapeProjection? raise @failure.Failure {
  let mut scene = None
  let mut shape = None
  for item in props {
    let local_scene = graphic_effect_node(item, "scene3d", [])
    let local_shape = graphic_effect_node(item, "sp3d", [
      "z", "extrusionH", "contourW", "prstMaterial",
    ])
    if scene is None {
      scene = local_scene
    }
    if shape is None {
      shape = local_shape
    }
  }
  if scene is None && shape is None {
    return None
  }
  let (lat, lon, roll, magnification, perspective) = if scene is Some(scene) {
    check_object_3d(theme, scene)
    let camera = scene.child("camera").unwrap()
    let (lat, lon, perspective) = camera_angles(
      camera.node.attribute("prst").unwrap(),
    ).unwrap()
    let rotation = camera.child("rot")
    fn angle(name : String) -> Double raise @failure.Failure {
      let value = number(
          rotation.bind(r => r.node.attribute(name)).unwrap_or("0"),
          0,
          21599999,
        ) /
        60000
      if value > 180 {
        value - 360
      } else {
        value
      }
    }
    let fov = number(
      camera.node.attribute("fov").unwrap_or("2700000"),
      0,
      10800000,
    )
    let zoom = number(
        camera.node.attribute("zoom").unwrap_or("100000"),
        1000,
        200000,
      ) /
      100000
    if (perspective && fov == 0) ||
      camera.node.attribute("zoom") is Some(_) ||
      (
        camera.node.attribute("prst") == Some("orthographicFront") &&
        ["lat", "lon", "rev"].any(name => angle(name) != 0)
      ) {
      report("3D projection approximated")
    }
    (
      if rotation is Some(_) {
        angle("lat")
      } else {
        lat
      },
      if rotation is Some(_) {
        angle("lon")
      } else {
        lon
      },
      angle("rev"),
      zoom,
      if perspective {
        fov / 10800000
      } else {
        0.0
      },
    )
  } else {
    (0.0, 0.0, 0.0, 1.0, 0.0)
  }
  let (extrusion, bevel, contour, extrusion_color, contour_color) = if shape
    is Some(shape) {
    check_object_3d(theme, shape)
    let extrusion = number(
        shape.node.attribute("extrusionH").unwrap_or("0"),
        0,
        2147483647,
      ) /
      12700
    let contour = number(
        shape.node.attribute("contourW").unwrap_or("0"),
        0,
        2147483647,
      ) /
      12700
    let bevel = shape
      .child("bevelT")
      .map(item => {
        let w = number(
            item.node.attribute("w").unwrap_or("76200"),
            0,
            2147483647,
          ) /
          12700
        let h = number(
            item.node.attribute("h").unwrap_or("76200"),
            0,
            2147483647,
          ) /
          12700
        (w + h) / 2
      })
      .unwrap_or(0)
    let extrusion_color = shape
      .child("extrusionClr")
      .map(item => color_rgba(theme, item).0)
      .unwrap_or("")
    let contour_color = shape
      .child("contourClr")
      .map(item => color_rgba(theme, item).0)
      .unwrap_or("")
    (extrusion, bevel, contour, extrusion_color, contour_color)
  } else {
    (0.0, 0.0, 0.0, "", "")
  }
  // A contour alone has no projected side on a flat, front-facing shape.
  let flat_front = lat == 0 && lon == 0 && extrusion == 0 && bevel == 0
  let contour = if flat_front { 0.0 } else { contour }
  if flat_front && roll == 0 && magnification == 1 && contour == 0 {
    return None
  }
  Some({
    lat,
    lon,
    roll,
    magnification,
    perspective,
    extrusion,
    bevel,
    contour,
    extrusion_color,
    contour_color,
  })
}

///|
fn ShapeProjection::matrix(
  self : ShapeProjection,
  g : Geometry,
) -> @layout.Matrix {
  let lat = self.lat.clamp(min=-85, max=85) * @math.PI / 180
  let lon = self.lon.clamp(min=-85, max=85) * @math.PI / 180
  let roll = self.roll * @math.PI / 180
  let x_scale = @math.cos(lon) * self.magnification
  let y_scale = @math.cos(lat) * self.magnification
  let skew = @math.sin(lat) * @math.sin(lon) * (1 + self.perspective)
  let c = @math.cos(roll)
  let s = @math.sin(roll)
  let a = c * x_scale
  let b = s * x_scale
  let d = s * skew + c * y_scale
  let c_axis = c * skew - s * y_scale
  let cx = g.width / 2
  let cy = g.height / 2
  { a, b, c: c_axis, d, e: cx - a * cx - c_axis * cy, f: cy - b * cx - d * cy, }
}

///|
fn Object::paint_projection(
  self : Object,
  geometry : Geometry,
  scene : ShapeProjection,
  output : Array[@layout.PositionedPrimitive],
  front : Bool,
) -> Unit raise @failure.Failure {
  guard self.has_fill() || self.image is Some(_) else { return }
  let path = self.shape_path(geometry)
  guard !path.is_empty() && path.length() <= 4096 else { return }
  let base = if self.fill.is_empty() { "808080" } else { self.fill }
  let style = @layout.PathStyle::solid()
  if front {
    if scene.bevel > 0 {
      let width = scene.bevel
        .min(geometry.width.min(geometry.height) / 6)
        .min(24)
      output.push(ClipPath(path, false))
      output.push(
        Path(path, "", path_shade(base, "lighten"), width * 2, {
          ..style,
          strokeAlpha: 0.72,
        }),
      )
      output.push(
        Path(path, "", path_shade(base, "darkenLess"), width, {
          ..style,
          strokeAlpha: 0.55,
        }),
      )
      output.push(Restore)
    }
    if scene.contour > 0 {
      let color = if scene.contour_color.is_empty() {
        path_shade(base, "darken")
      } else {
        scene.contour_color
      }
      output.push(Path(path, "", color, scene.contour.min(32), style))
    }
  } else if scene.extrusion > 0 {
    let depth = scene.extrusion
      .min(geometry.width.max(geometry.height) / 2)
      .min(96)
    let facing = if scene.lon == 0 {
      0.2
    } else {
      @math.sin(scene.lon * @math.PI / 180)
    }
    let elevation = if scene.lat == 0 {
      0.2
    } else {
      @math.sin(scene.lat * @math.PI / 180)
    }
    let color = if scene.extrusion_color.is_empty() {
      path_shade(base, "darken")
    } else {
      scene.extrusion_color
    }
    for layer = 8; layer >= 1; layer = layer - 1 {
      let offset = depth * layer.to_double() / 8
      output.push(
        Transform({
          ..@layout.Matrix::identity(),
          e: facing * offset,
          f: elevation * offset,
        }),
      )
      output.push(Path(path, color, "", 0, style))
      output.push(Restore)
    }
  }
}
