///|
priv struct SlideObjectIndex {
  objects : Array[Object]
  positions : Map[String, Int32]
  connectors : Array[Object]
  mut connections : Map[String, Array[Int32]]?
}

///|
fn Slide::index_objects(self : Slide) -> SlideObjectIndex {
  if self.object_index is Some(index) &&
    physical_equal(index.objects, self.objects) {
    return index
  }
  let positions : Map[String, Int32] = Map([])
  for i, object in self.objects {
    if !positions.contains(object.id) {
      positions[object.id] = i
    }
  }
  let connectors = self.objects.filter(object => {
    object.source.node.name == "cxnSp"
  })
  let index = {
    objects: self.objects,
    positions,
    connectors,
    connections: None,
  }
  self.object_index = Some(index)
  index
}

///|
fn Slide::find_object(self : Slide, id : String) -> Object? {
  self.index_objects().positions.get(id).map(i => self.objects[i])
}

///|
fn Slide::connections(
  self : Slide,
) -> Map[String, Array[Int32]] raise @failure.Failure {
  let index = self.index_objects()
  if index.connections is Some(connections) {
    return connections
  }
  let connections : Map[String, Array[Int32]] = Map([])
  for i, object in self.objects {
    if object.source.node.name == "cxnSp" &&
      object.source.tree.part == self.tree.part {
      for target in object.connector_targets() {
        connections.get_or_init(target, () => []).push(i)
      }
    }
  }
  index.connections = Some(connections)
  connections
}
