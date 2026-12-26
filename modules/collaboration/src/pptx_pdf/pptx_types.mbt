///|
/// Deterministic Kleppmann/Loro movable tree engine for P50 PPTX collaboration
/// (`pptx.slides`, `pptx.shapes`, `pptx.text`).
///
/// Uses P46 causal topological replay `(lamport, replica_id, counter, step)`,
/// common-prefix rollback on late arrivals, `@crdt.CollabDoc` UTF-16 text
/// sequences with DrawingML paragraph props, atomic group/ungroup batches,
/// SHA-256 verified assets, and deterministic conflict recording.

///|
#derive(Eq, Debug)
pub(all) enum PptxScope {
  Slides
  Shapes
  Text
}

///|
pub fn PptxScope::as_str(self : PptxScope) -> String {
  match self {
    Slides => "pptx.slides"
    Shapes => "pptx.shapes"
    Text => "pptx.text"
  }
}

///|
#derive(Eq, Debug)
pub(all) enum PptxNodeKind {
  Root
  Slide
  Group
  Shape
  Connector
  TextBox
  TableCell
  Image
}

///|
fn can_parent(parent : PptxNodeKind, child : PptxNodeKind) -> Bool {
  match (parent, child) {
    (Root, Slide) => true
    (Slide, Group | Shape | Connector | TextBox | Image) => true
    (Group, Group | Shape | Connector | TextBox | Image) => true
    (Shape, TableCell) => true
    _ => false
  }
}

///|
/// DrawingML paragraph properties preserved alongside CRDT UTF-16 text.
#derive(Eq, Debug)
pub(all) struct DrawingParagraphProps {
  align : String
  line_spacing_pct : Int32
  space_before_pt : Double
  space_after_pt : Double
  indent_pt : Double
  bullet : String
  rtl : Bool
}

///|
pub fn DrawingParagraphProps::default() -> DrawingParagraphProps {
  {
    align: "l",
    line_spacing_pct: 100,
    space_before_pt: 0.0,
    space_after_pt: 0.0,
    indent_pt: 0.0,
    bullet: "",
    rtl: false,
  }
}

///|
/// Stable PPTX tree node; `spId`, page index, and array positions are projection-only.
pub struct PptxNode {
  node_id : String
  kind : PptxNodeKind
  mut parent_id : String
  children : Array[String]
  mut transform : Affine2D
  mut revision : String
  mut alive : Bool
  mut fill : String
  rel_id : String
  asset_sha256 : String
  connector_start : String
  connector_end : String
  mut master_ref : String
  mut layout_ref : String
  mut notes_ref : String
  mut anim_ref : String
  mut paragraph_props : DrawingParagraphProps
  created_by : String
  mut last_writer : String
  mut deleted_by : String
  mut deleted_at_op : String
}

///|
fn PptxNode::clone_node(self : PptxNode) -> PptxNode {
  {
    node_id: self.node_id,
    kind: self.kind,
    parent_id: self.parent_id,
    children: self.children.copy(),
    transform: self.transform,
    revision: self.revision,
    alive: self.alive,
    fill: self.fill,
    rel_id: self.rel_id,
    asset_sha256: self.asset_sha256,
    connector_start: self.connector_start,
    connector_end: self.connector_end,
    master_ref: self.master_ref,
    layout_ref: self.layout_ref,
    notes_ref: self.notes_ref,
    anim_ref: self.anim_ref,
    paragraph_props: self.paragraph_props,
    created_by: self.created_by,
    last_writer: self.last_writer,
    deleted_by: self.deleted_by,
    deleted_at_op: self.deleted_at_op,
  }
}

///|
/// Semantic move payload matching the P50 specification.
#derive(Eq, Debug)
pub(all) struct MoveOpPayload {
  op_id : @crdt.OpId
  node_id : String
  parent_id : String
  before_id : String?
  transform : Affine2D
  parent_revision : String
  expected_parent_world : Affine2D?
}

///|
/// Immutable PPTX operations replayed in causal topological order.
#derive(Eq, Debug)
pub(all) enum PptxOpKind {
  CreateNode(
    node_id~ : String,
    kind~ : PptxNodeKind,
    parent_id~ : String,
    before_id~ : String?,
    transform~ : Affine2D,
    fill~ : String,
    rel_id~ : String,
    asset_sha256~ : String,
    connector_start~ : String,
    connector_end~ : String,
    master_ref~ : String,
    layout_ref~ : String,
  )
  MoveNode(MoveOpPayload)
  DeleteNode(node_id~ : String)
  SetFill(node_id~ : String, fill~ : String)
  SetGeometry(
    node_id~ : String,
    transform~ : Affine2D,
    parent_revision~ : String,
  )
  TextEdit(
    node_id~ : String,
    update_v1~ : Bytes,
    paragraph_props~ : DrawingParagraphProps?,
  )
  GroupNodes(
    group_id~ : String,
    parent_id~ : String,
    before_id~ : String?,
    member_ids~ : Array[String],
    group_world_transform~ : Affine2D,
    member_world_transforms~ : Array[Affine2D],
    parent_revision~ : String,
  )
  UngroupNode(
    group_id~ : String,
    target_parent_id~ : String,
    before_id~ : String?,
    parent_revision~ : String,
  )
  DuplicateSubtree(
    source_root_id~ : String,
    new_parent_id~ : String,
    before_id~ : String?,
    id_map~ : Array[(String, String)],
    rel_id_map~ : Array[(String, String)],
  )
  SetDependencies(
    node_id~ : String,
    master_ref~ : String,
    layout_ref~ : String,
    notes_ref~ : String,
    anim_ref~ : String,
  )
}

///|
/// One causal log operation indexed by `@crdt.OpId`.
#derive(Eq, Debug)
pub(all) struct PptxLogOp {
  id : @crdt.OpId
  lamport : UInt64
  preds : Array[@crdt.OpId]
  author_id : String
  kind : PptxOpKind
  batch_id : String
}

///|
/// Deterministic conflict entry preserved alongside the tree projection.
#derive(Eq, Debug)
pub(all) struct PptxConflict {
  op_id : String
  node_id : String
  target_parent_id : String
  reason : String
  detail : String
  attempted_transform : Affine2D?
}

///|
/// Exportable deleted-object + concurrent-edit record.
#derive(Eq, Debug)
pub(all) struct DeletedBranchRecord {
  node_id : String
  kind : PptxNodeKind
  deleted_by : String
  deleted_at_op : String
  concurrent_edit_ops : Array[String]
  preserved_text : String
}

///|
/// Projection-only `spId` mapping computed from stable identities.
#derive(Eq, Debug)
pub(all) struct ShapeProjection {
  node_id : String
  sp_id : Int32
  slide_id : String
  slide_index : Int32
  depth : Int32
  parent_id : String
}

///|
/// Result of submitting a batch to `PptxCollabEngine`.
#derive(Eq, Debug)
pub(all) struct PptxSubmitResult {
  integrated : Array[String]
  duplicates : Array[String]
  quarantined : Array[String]
  rolled_back_to : Int32?
  new_conflicts : Array[PptxConflict]
}

///|
/// Derived state snapshot enabling exact common-prefix rollback on late arrival.
struct TreeSnapshot {
  nodes : Map[String, PptxNode]
  conflicts : Array[PptxConflict]
  deleted_nodes : Map[String, Array[String]]
  last_geom_writer : Map[String, (String, Affine2D)]
  group_members_at_create : Map[String, Array[String]]
  group_added_by_peer : Map[String, Array[(String, String)]]
}

///|
fn TreeSnapshot::empty() -> TreeSnapshot {
  let root : PptxNode = {
    node_id: "root",
    kind: Root,
    parent_id: "",
    children: [],
    transform: Affine2D::identity(),
    revision: "rev:0",
    alive: true,
    fill: "",
    rel_id: "",
    asset_sha256: "",
    connector_start: "",
    connector_end: "",
    master_ref: "",
    layout_ref: "",
    notes_ref: "",
    anim_ref: "",
    paragraph_props: DrawingParagraphProps::default(),
    created_by: "system",
    last_writer: "system",
    deleted_by: "",
    deleted_at_op: "",
  }
  let nodes : Map[String, PptxNode] = Map([])
  nodes["root"] = root
  {
    nodes,
    conflicts: [],
    deleted_nodes: Map([]),
    last_geom_writer: Map([]),
    group_members_at_create: Map([]),
    group_added_by_peer: Map([]),
  }
}

///|
fn TreeSnapshot::clone_state(self : TreeSnapshot) -> TreeSnapshot {
  let nodes : Map[String, PptxNode] = Map([])
  for k, v in self.nodes {
    nodes[k] = v.clone_node()
  }
  let deleted_nodes : Map[String, Array[String]] = Map([])
  for k, v in self.deleted_nodes {
    deleted_nodes[k] = v.copy()
  }
  let last_geom_writer : Map[String, (String, Affine2D)] = Map([])
  for k, v in self.last_geom_writer {
    last_geom_writer[k] = v
  }
  let group_members_at_create : Map[String, Array[String]] = Map([])
  for k, v in self.group_members_at_create {
    group_members_at_create[k] = v.copy()
  }
  let group_added_by_peer : Map[String, Array[(String, String)]] = Map([])
  for k, v in self.group_added_by_peer {
    group_added_by_peer[k] = v.copy()
  }
  {
    nodes,
    conflicts: self.conflicts.copy(),
    deleted_nodes,
    last_geom_writer,
    group_members_at_create,
    group_added_by_peer,
  }
}
