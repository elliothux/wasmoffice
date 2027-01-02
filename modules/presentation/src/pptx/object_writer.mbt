///|
/// Surgical XML patch builders for shape `<a:xfrm>` bounds and `<p:pic><p:blipFill>`
/// crop (`<a:srcRect>`) and opacity (`<a:alphaModFix>`).

///|
fn compute_ancestor_group_transform(
  doc : @xml.XmlDocument,
  node_id : Int32,
) -> GroupTransform {
  let nodes = doc.nodes()
  let chain : Array[Int32] = []
  let mut cur = nodes[node_id].parent
  while cur >= 0 {
    let n = nodes[cur]
    if is_p(n, "grpSp") {
      chain.push(cur)
    }
    cur = n.parent
  }
  let mut xfrm = GroupTransform::identity()
  let mut i = chain.length() - 1
  while i >= 0 {
    xfrm = xfrm.compose_child(doc, chain[i])
    i -= 1
  }
  xfrm
}

///|
fn invert_bounds_for_group(
  xfrm : GroupTransform,
  world : @model.ShapeBoundsEmu,
) -> @model.ShapeBoundsEmu raise @base.CoreError {
  if xfrm.sx == 1.0 && xfrm.sy == 1.0 && xfrm.tx == 0.0 && xfrm.ty == 0.0 {
    return world
  }
  guard xfrm.sx != 0.0 && xfrm.sy != 0.0 else {
    raise @base.InvalidTarget(
      reason="cannot update bounds inside degenerate zero-scale group transform",
    )
  }
  let lx = ((world.x.to_double() - xfrm.tx) / xfrm.sx).round().to_int64()
  let ly = ((world.y.to_double() - xfrm.ty) / xfrm.sy).round().to_int64()
  let lcx = (world.cx.to_double() / xfrm.sx).round().to_int64().max(0L)
  let lcy = (world.cy.to_double() / xfrm.sy).round().to_int64().max(0L)
  @model.ShapeBoundsEmu::new(x=lx, y=ly, cx=lcx, cy=lcy)
}

///|
fn patch_attr_or_insert(
  node : @xml.XmlNode,
  attr_name : String,
  value : String,
  patches : Array[@xml.XmlPatch],
) -> Unit {
  match node.find_attribute(attr_name) {
    Some(attr) =>
      if attr.value != value {
        patches.push(
          @xml.XmlPatch::new(
            start=attr.value_start,
            end=attr.value_end,
            replacement=value,
          ),
        )
      }
    None => ()
  }
}

///|
fn build_or_patch_pair_attrs(
  doc : @xml.XmlDocument,
  elem_id : Int32,
  k1 : String,
  v1 : String,
  k2 : String,
  v2 : String,
  patches : Array[@xml.XmlPatch],
) -> Unit raise @base.CoreError {
  let node = doc.nodes()[elem_id]
  let has1 = node.find_attribute(k1) is Some(_)
  let has2 = node.find_attribute(k2) is Some(_)
  if has1 && has2 {
    patch_attr_or_insert(node, k1, v1, patches)
    patch_attr_or_insert(node, k2, v2, patches)
    return
  }
  let extra : Array[(String, String)] = []
  if !has1 {
    extra.push((k1, v1))
  }
  if !has2 {
    extra.push((k2, v2))
  }
  let omit : Array[String] = []
  let rebuilt_attrs : Array[(String, String)] = []
  for attr in node.attributes {
    if attr.local_name == k1 && attr.prefix is None {
      omit.push(attr.qualified_name)
      rebuilt_attrs.push((k1, v1))
    } else if attr.local_name == k2 && attr.prefix is None {
      omit.push(attr.qualified_name)
      rebuilt_attrs.push((k2, v2))
    }
  }
  for pair in extra {
    rebuilt_attrs.push(pair)
  }
  let open = doc.build_opening_tag(
    elem_id,
    omit_attr_qnames=omit,
    extra_attrs=rebuilt_attrs,
  )
  let tag_end = if node.empty { node.raw_end } else { node.opening_end }
  let replacement = if node.empty {
    open.unsafe_substring(start=0, end=open.length() - 1) + "/>"
  } else {
    open
  }
  patches.push(
    @xml.XmlPatch::new(start=node.raw_start, end=tag_end, replacement~),
  )
}

///|
fn append_xfrm_element_patches(
  doc : @xml.XmlDocument,
  xfrm_id : Int32,
  bounds : @model.ShapeBoundsEmu,
  patches : Array[@xml.XmlPatch],
) -> Unit raise @base.CoreError {
  let nodes = doc.nodes()
  let xfrm_node = nodes[xfrm_id]
  let (a_prefix, a_xmlns) = doc.resolve_tag_context(xfrm_id, A_NS)
  let off_opt = first_child(doc, xfrm_id, A_NS, "off")
  let ext_opt = first_child(doc, xfrm_id, A_NS, "ext")
  if off_opt is Some(off_id) {
    build_or_patch_pair_attrs(
      doc,
      off_id,
      "x",
      bounds.x.to_string(),
      "y",
      bounds.y.to_string(),
      patches,
    )
  }
  if ext_opt is Some(ext_id) {
    build_or_patch_pair_attrs(
      doc,
      ext_id,
      "cx",
      bounds.cx.to_string(),
      "cy",
      bounds.cy.to_string(),
      patches,
    )
  }
  if off_opt is None || ext_opt is None {
    let buf = StringBuilder()
    if off_opt is None {
      buf.write_string(
        "<\{a_prefix}off\{a_xmlns} x=\"\{bounds.x}\" y=\"\{bounds.y}\"/>",
      )
    }
    if ext_opt is None {
      buf.write_string(
        "<\{a_prefix}ext\{a_xmlns} cx=\"\{bounds.cx}\" cy=\"\{bounds.cy}\"/>",
      )
    }
    let frag = buf.to_string()
    doc.verify_fragment_semantic(xfrm_id, frag, expected_canonical_ns=A_NS)
    if xfrm_node.empty {
      patches.push(
        @xml.XmlPatch::new(
          start=xfrm_node.raw_end - 2,
          end=xfrm_node.raw_end,
          replacement=">\{frag}</\{xfrm_node.qualified_name}>",
        ),
      )
    } else {
      patches.push(
        @xml.XmlPatch::new(
          start=xfrm_node.closing_start,
          end=xfrm_node.closing_start,
          replacement=frag,
        ),
      )
    }
  }
}

///|
fn append_shape_bounds_patches(
  doc : @xml.XmlDocument,
  shape_node_id : Int32,
  world_bounds : @model.ShapeBoundsEmu,
  patches : Array[@xml.XmlPatch],
) -> Unit raise @base.CoreError {
  let nodes = doc.nodes()
  let shape_node = nodes[shape_node_id]
  let group_xfrm = compute_ancestor_group_transform(doc, shape_node_id)
  let bounds = invert_bounds_for_group(group_xfrm, world_bounds)
  if is_p(shape_node, "graphicFrame") {
    match first_child(doc, shape_node_id, P_NS, "xfrm") {
      Some(xfrm_id) =>
        append_xfrm_element_patches(doc, xfrm_id, bounds, patches)
      None => {
        let (p_prefix, p_xmlns) = doc.resolve_tag_context(shape_node_id, P_NS)
        let (a_prefix, a_xmlns) = doc.resolve_tag_context(shape_node_id, A_NS)
        let frag = "<\{p_prefix}xfrm\{p_xmlns}><\{a_prefix}off\{a_xmlns} x=\"\{bounds.x}\" y=\"\{bounds.y}\"/><\{a_prefix}ext\{a_xmlns} cx=\"\{bounds.cx}\" cy=\"\{bounds.cy}\"/></\{p_prefix}xfrm>"
        doc.verify_fragment_semantic(
          shape_node_id,
          frag,
          expected_canonical_ns=P_NS,
        )
        let insert_pos = match
          first_child(doc, shape_node_id, P_NS, "nvGraphicFramePr") {
          Some(nv_id) => nodes[nv_id].raw_end
          None => shape_node.opening_end
        }
        patches.push(
          @xml.XmlPatch::new(start=insert_pos, end=insert_pos, replacement=frag),
        )
      }
    }
    return
  }
  match first_child(doc, shape_node_id, P_NS, "spPr") {
    Some(sp_pr_id) => {
      let sp_pr_node = nodes[sp_pr_id]
      match first_child(doc, sp_pr_id, A_NS, "xfrm") {
        Some(xfrm_id) =>
          append_xfrm_element_patches(doc, xfrm_id, bounds, patches)
        None => {
          let (a_prefix, a_xmlns) = doc.resolve_tag_context(sp_pr_id, A_NS)
          let frag = "<\{a_prefix}xfrm\{a_xmlns}><\{a_prefix}off\{a_xmlns} x=\"\{bounds.x}\" y=\"\{bounds.y}\"/><\{a_prefix}ext\{a_xmlns} cx=\"\{bounds.cx}\" cy=\"\{bounds.cy}\"/></\{a_prefix}xfrm>"
          doc.verify_fragment_semantic(
            sp_pr_id,
            frag,
            expected_canonical_ns=A_NS,
          )
          if sp_pr_node.empty {
            patches.push(
              @xml.XmlPatch::new(
                start=sp_pr_node.raw_end - 2,
                end=sp_pr_node.raw_end,
                replacement=">\{frag}</\{sp_pr_node.qualified_name}>",
              ),
            )
          } else {
            patches.push(
              @xml.XmlPatch::new(
                start=sp_pr_node.opening_end,
                end=sp_pr_node.opening_end,
                replacement=frag,
              ),
            )
          }
        }
      }
    }
    None => {
      let (p_prefix, p_xmlns) = doc.resolve_tag_context(shape_node_id, P_NS)
      let (a_prefix, a_xmlns) = doc.resolve_tag_context(shape_node_id, A_NS)
      let frag = "<\{p_prefix}spPr\{p_xmlns}><\{a_prefix}xfrm\{a_xmlns}><\{a_prefix}off\{a_xmlns} x=\"\{bounds.x}\" y=\"\{bounds.y}\"/><\{a_prefix}ext\{a_xmlns} cx=\"\{bounds.cx}\" cy=\"\{bounds.cy}\"/></\{a_prefix}xfrm></\{p_prefix}spPr>"
      doc.verify_fragment_semantic(
        shape_node_id,
        frag,
        expected_canonical_ns=P_NS,
      )
      let insert_pos = match first_child(doc, shape_node_id, P_NS, "txBody") {
        Some(tx_id) => nodes[tx_id].raw_start
        None => shape_node.closing_start
      }
      patches.push(
        @xml.XmlPatch::new(start=insert_pos, end=insert_pos, replacement=frag),
      )
    }
  }
}

///|
fn build_src_rect_xml(
  a_prefix : String,
  a_xmlns : String,
  style : @model.PictureStyle,
) -> String {
  let buf = StringBuilder()
  buf.write_string("<\{a_prefix}srcRect\{a_xmlns}")
  if style.crop_l > 0 {
    buf.write_string(" l=\"\{style.crop_l}\"")
  }
  if style.crop_t > 0 {
    buf.write_string(" t=\"\{style.crop_t}\"")
  }
  if style.crop_r > 0 {
    buf.write_string(" r=\"\{style.crop_r}\"")
  }
  if style.crop_b > 0 {
    buf.write_string(" b=\"\{style.crop_b}\"")
  }
  buf.write_string("/>")
  buf.to_string()
}

///|
fn append_picture_style_patches(
  doc : @xml.XmlDocument,
  pic_node_id : Int32,
  style : @model.PictureStyle,
  patches : Array[@xml.XmlPatch],
) -> Unit raise @base.CoreError {
  guard first_child(doc, pic_node_id, P_NS, "blipFill") is Some(bf_id) else {
    return
  }
  let nodes = doc.nodes()
  let bf_node = nodes[bf_id]
  let (a_prefix, a_xmlns) = doc.resolve_tag_context(bf_id, A_NS)
  // 1. Patch <a:alphaModFix amt="..."/> inside <a:blip>.
  let blip_opt = first_child(doc, bf_id, A_NS, "blip")
  if blip_opt is Some(blip_id) {
    let blip_node = nodes[blip_id]
    let (ba_prefix, ba_xmlns) = doc.resolve_tag_context(blip_id, A_NS)
    match first_child(doc, blip_id, A_NS, "alphaModFix") {
      Some(amf_id) => {
        let amf_node = nodes[amf_id]
        if !style.has_opacity() {
          patches.push(
            @xml.XmlPatch::new(
              start=amf_node.raw_start,
              end=amf_node.raw_end,
              replacement="",
            ),
          )
        } else {
          let amt_str = style.opacity_pct.to_string()
          match amf_node.find_attribute("amt") {
            Some(attr) =>
              if attr.value != amt_str {
                patches.push(
                  @xml.XmlPatch::new(
                    start=attr.value_start,
                    end=attr.value_end,
                    replacement=amt_str,
                  ),
                )
              }
            None => {
              let open = doc.build_opening_tag(amf_id, extra_attrs=[
                ("amt", amt_str),
              ])
              let tag_end = if amf_node.empty {
                amf_node.raw_end
              } else {
                amf_node.opening_end
              }
              let rep = if amf_node.empty {
                open.unsafe_substring(start=0, end=open.length() - 1) + "/>"
              } else {
                open
              }
              patches.push(
                @xml.XmlPatch::new(
                  start=amf_node.raw_start,
                  end=tag_end,
                  replacement=rep,
                ),
              )
            }
          }
        }
      }
      None =>
        if style.has_opacity() {
          let frag = "<\{ba_prefix}alphaModFix\{ba_xmlns} amt=\"\{style.opacity_pct}\"/>"
          doc.verify_fragment_semantic(
            blip_id,
            frag,
            expected_canonical_ns=A_NS,
          )
          if blip_node.empty {
            patches.push(
              @xml.XmlPatch::new(
                start=blip_node.raw_end - 2,
                end=blip_node.raw_end,
                replacement=">\{frag}</\{blip_node.qualified_name}>",
              ),
            )
          } else {
            let insert_pos = match first_child(doc, blip_id, A_NS, "extLst") {
              Some(ext_id) => nodes[ext_id].raw_start
              None => blip_node.closing_start
            }
            patches.push(
              @xml.XmlPatch::new(
                start=insert_pos,
                end=insert_pos,
                replacement=frag,
              ),
            )
          }
        }
    }
  }
  // 2. Patch <a:srcRect l="..." t="..." r="..." b="..."/> directly under <p:blipFill>.
  match first_child(doc, bf_id, A_NS, "srcRect") {
    Some(sr_id) => {
      let sr_node = nodes[sr_id]
      if !style.has_crop() {
        patches.push(
          @xml.XmlPatch::new(
            start=sr_node.raw_start,
            end=sr_node.raw_end,
            replacement="",
          ),
        )
      } else {
        let rep = build_src_rect_xml(a_prefix, a_xmlns, style)
        doc.verify_fragment_semantic(bf_id, rep, expected_canonical_ns=A_NS)
        patches.push(
          @xml.XmlPatch::new(
            start=sr_node.raw_start,
            end=sr_node.raw_end,
            replacement=rep,
          ),
        )
      }
    }
    None =>
      if style.has_crop() {
        let frag = build_src_rect_xml(a_prefix, a_xmlns, style)
        doc.verify_fragment_semantic(bf_id, frag, expected_canonical_ns=A_NS)
        let insert_pos = match blip_opt {
          Some(blip_id) => nodes[blip_id].raw_end
          None =>
            if bf_node.empty {
              bf_node.raw_end
            } else {
              bf_node.opening_end
            }
        }
        if bf_node.empty {
          patches.push(
            @xml.XmlPatch::new(
              start=bf_node.raw_end - 2,
              end=bf_node.raw_end,
              replacement=">\{frag}</\{bf_node.qualified_name}>",
            ),
          )
        } else {
          patches.push(
            @xml.XmlPatch::new(
              start=insert_pos,
              end=insert_pos,
              replacement=frag,
            ),
          )
        }
      }
  }
}
