///|
test "PPTX paints a stored VML OLE image at a zero offset and keeps the source immutable" {
  legacy_ole_preview_regression() catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("\{code} \{part}: \{message}")
    error => raise error
  }
}

///|
fn legacy_ole_preview_regression() -> Unit raise {
  let budget = @archive.Budget::default()
  let baseline = Session::create(budget)
  defer baseline.close()
  let opc = @opc.Package::open(baseline.save(0), budget)
  defer opc.close()
  let part = "ppt/slides/slide1.xml"
  let frame =
    $|<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="2" name="Linked object"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>
    $|<p:xfrm><a:off x="0" y="0"/><a:ext cx="914400" cy="457200"/></p:xfrm>
    $|<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/presentationml/2006/ole">
    $|<p:oleObj xmlns:r="\{relationship_uri}" spid="_x0000_s2" r:id="object"><p:link/></p:oleObj></a:graphicData></a:graphic></p:graphicFrame>
  let vml =
    #|<xml xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office">
    #|<v:shapetype id="picture" o:spt="75" filled="f" stroked="f" coordsize="21600,21600" path="m@4@5l@4@11@9@11@9@5xe">
    #|<v:stroke joinstyle="miter"/><v:formulas>
    #|<v:f eqn="if lineDrawn pixelLineWidth 0"/><v:f eqn="sum @0 1 0"/><v:f eqn="sum 0 0 @1"/><v:f eqn="prod @2 1 2"/>
    #|<v:f eqn="prod @3 21600 pixelWidth"/><v:f eqn="prod @3 21600 pixelHeight"/><v:f eqn="sum @0 0 1"/><v:f eqn="prod @6 1 2"/>
    #|<v:f eqn="prod @7 21600 pixelWidth"/><v:f eqn="sum @8 21600 0"/><v:f eqn="prod @7 21600 pixelHeight"/><v:f eqn="sum @10 21600 0"/>
    #|</v:formulas><v:path o:extrusionok="f" gradientshapeok="t" o:connecttype="rect"/><o:lock v:ext="edit" aspectratio="t"/>
    #|</v:shapetype><v:shape id="_x0000_s2" type="#picture" style="position:absolute;left:0;top:0;width:1in;height:36pt">
    #|<v:imagedata o:relid="snapshot"/><v:shadow color="black"/></v:shape></xml>
  let package_rels = "http://schemas.openxmlformats.org/package/2006/relationships"
  let slide_rels = "ppt/slides/_rels/slide1.xml.rels"
  let vml_part = "ppt/drawings/preview.vml"
  let raster = "ppt/media/snapshot.png"
  let entries : Map[String, Bytes] = Map([
    (
      part,
      @utf8.encode(
        @utf8.decode(opc.read(part)).replace(
          old="</p:spTree>",
          new=frame + "</p:spTree>",
        ),
      ),
    ),
    (
      slide_rels,
      @utf8.encode(
        @utf8.decode(opc.read(slide_rels)).replace(
          old="</Relationships>",
          new="<Relationship Id=\"picture\" Type=\"\{relationship_uri}/vmlDrawing\" Target=\"../drawings/preview.vml\"/><Relationship Id=\"object\" Type=\"\{relationship_uri}/oleObject\" TargetMode=\"External\" Target=\"https://example.invalid/object\"/></Relationships>",
        ),
      ),
    ),
    (
      "[Content_Types].xml",
      @utf8.encode(
        @utf8.decode(opc.read("[Content_Types].xml")).replace(
          old="</Types>",
          new="<Default Extension=\"vml\" ContentType=\"application/vnd.openxmlformats-officedocument.vmlDrawing\"/><Default Extension=\"png\" ContentType=\"image/png\"/></Types>",
        ),
      ),
    ),
    (
      "ppt/drawings/_rels/preview.vml.rels",
      @utf8.encode(
        "<Relationships xmlns=\"\{package_rels}\"><Relationship Id=\"snapshot\" Type=\"\{relationship_uri}/image\" Target=\"../media/snapshot.png\"/></Relationships>",
      ),
    ),
    (raster, @image.encode_png(1, 1, [34, 68, 102, 255])),
  ])
  let probe = @layout.TextProbe::new()
  defer probe.close()
  for
    (source, supported) in [
      (vml, true),
      (vml.replace(old="left:0", new="left:2"), false),
      (vml.replace(old="sum @8 21600 0", new="sum @8 18000 0"), false),
      (
        vml.replace(
          old="<v:shadow color=\"black\"/>",
          new="<v:shadow on=\"t\"/>",
        ),
        false,
      ),
    ] {
    entries[vml_part] = @utf8.encode(source)
    let original = opc.save(entries)
    let session = Session::open(original, budget)
    defer session.close()
    let object = session.current().object(part + "#2")
    if supported {
      assert_eq(object.kind, "ole")
      assert_eq(object.image, Some(raster))
      assert_eq(object.diagnostic, "")
      assert_eq(object.read_only, "Stored OLE previews are read-only")
      let print = session.print_layout(0, false, false, probe, Map([]))
      assert_true(
        print.pages[0].primitives.any(primitive => {
          primitive is Image(image, _) && image.key == raster
        }),
      )
    } else {
      assert_true(object.image is None)
      assert_eq(object.diagnostic, "Missing stored OLE picture")
    }
    assert_eq(session.save(0), original)
  }
}
