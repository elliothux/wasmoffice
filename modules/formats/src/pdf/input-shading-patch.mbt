///|
priv struct PdfMeshPatch {
  points : Array[(Double, Double)]
  corners : Array[Array[Double]]
}

///|
fn PdfMeshReader::patch_triangles(
  self : PdfMeshReader,
  tensor : Bool,
  resolution : Double,
) -> Array[PdfMeshTriangle] raise {
  let count = if tensor { 16 } else { 12 }
  let patches : Array[PdfMeshPatch] = []
  let mut steps = 4
  let total = self.bytes.length() * 8
  while total - self.offset >= self.flag_bits + self.coord_bits * 16 {
    guard patches.length() < 1024 else {
      @failure.reject("limit-exceeded", "PDF mesh patch count exceeds budget")
    }
    let flag = self.read(self.flag_bits)
    let points : Array[(Double, Double)] = []
    let corners : Array[Array[Double]] = []
    if flag != 0 {
      guard flag <= 3 && patches.last() is Some(prior) else {
        @failure.reject(
          "invalid-pdf", "Invalid PDF patch mesh continuation flag",
        )
      }
      for i in 0..<4 {
        points.push(prior.points[(flag * 3 + i) % 12])
      }
      corners.push(prior.corners[flag])
      corners.push(prior.corners[(flag + 1) % 4])
    }
    for _ in points.length()..<count {
      points.push(self.point())
    }
    for _ in corners.length()..<4 {
      corners.push(self.samples())
    }
    let patch : PdfMeshPatch = { points, corners, }
    steps = steps.max(patch.steps(resolution))
    patches.push(patch)
  }
  guard total - self.offset <= 7 else {
    @failure.reject("invalid-pdf", "Truncated PDF patch mesh")
  }
  while steps > 4 && patches.length() * steps * steps > 32768 {
    steps /= 2
  }
  @pdfcore.sdk_check(patches.length() * (steps + 1) * (steps + 1) * 16)
  let triangles : Array[PdfMeshTriangle] = []
  for patch in patches {
    let mut last : Array[PdfMeshVertex] = []
    for j in 0..<=steps {
      let v = j.to_double() / steps.to_double()
      let row = Array::makei(steps + 1, i => {
        patch.vertex(i.to_double() / steps.to_double(), v, tensor)
      })
      if !last.is_empty() {
        for i in 0..<steps {
          triangles.push(PdfMeshTriangle(last[i], row[i], last[i + 1]))
          triangles.push(PdfMeshTriangle(row[i], last[i + 1], row[i + 1]))
        }
      }
      last = row
    }
  }
  triangles
}

///|
fn PdfMeshPatch::steps(self : PdfMeshPatch, resolution : Double) -> Int32 {
  let mut curvature = 0.0
  for side in 0..<4 {
    let start = self.points[side * 3]
    let end = self.points[(side * 3 + 3) % 12]
    for i in 1..<=2 {
      let point = self.points[side * 3 + i]
      let t = i.to_double() / 3
      let x = point.0 - (start.0 + t * (end.0 - start.0))
      let y = point.1 - (start.1 + t * (end.1 - start.1))
      curvature = curvature.max((x * x + y * y).sqrt())
    }
  }
  let detail = (curvature / resolution).sqrt()
  if detail <= 4 {
    4
  } else if detail <= 8 {
    8
  } else if detail <= 16 {
    16
  } else {
    32
  }
}

///|
fn mesh_bezier(t : Double) -> Array[Double] {
  let s = 1.0 - t
  [s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t]
}

///|
fn PdfMeshPatch::vertex(
  self : PdfMeshPatch,
  u : Double,
  v : Double,
  tensor : Bool,
) -> PdfMeshVertex {
  let weights = [(1.0 - u) * (1.0 - v), u * (1.0 - v), u * v, (1.0 - u) * v]
  let samples = Array::makei(self.corners[0].length(), i => {
    weights[0] * self.corners[0][i] +
    weights[1] * self.corners[1][i] +
    weights[2] * self.corners[2][i] +
    weights[3] * self.corners[3][i]
  })
  let horizontal = mesh_bezier(u)
  let vertical = mesh_bezier(v)
  let points = self.points
  let mut x = 0.0
  let mut y = 0.0
  if tensor {
    let order = [0, 1, 2, 3, 11, 12, 13, 4, 10, 15, 14, 5, 9, 8, 7, 6]
    for row in 0..<4 {
      for col in 0..<4 {
        let weight = horizontal[col] * vertical[row]
        let point = points[order[row * 4 + col]]
        x += weight * point.0
        y += weight * point.1
      }
    }
  } else {
    let top = [0, 1, 2, 3]
    let bottom = [9, 8, 7, 6]
    let left = [0, 11, 10, 9]
    let right = [3, 4, 5, 6]
    for i in 0..<4 {
      let a = points[top[i]]
      let b = points[bottom[i]]
      let c = points[left[i]]
      let d = points[right[i]]
      x += horizontal[i] * ((1 - v) * a.0 + v * b.0) +
        vertical[i] * ((1 - u) * c.0 + u * d.0)
      y += horizontal[i] * ((1 - v) * a.1 + v * b.1) +
        vertical[i] * ((1 - u) * c.1 + u * d.1)
      x -= weights[i] * points[i * 3].0
      y -= weights[i] * points[i * 3].1
    }
  }
  { x, y, samples, }
}
