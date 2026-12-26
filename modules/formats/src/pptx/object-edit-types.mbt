///|
pub(all) enum CustomPathCommand {
  MoveTo(Double, Double)
  LineTo(Double, Double)
  QuadTo(Double, Double, Double, Double)
  CubicTo(Double, Double, Double, Double, Double, Double)
  Close
}

///|
pub(all) enum ObjectEdit {
  InsertMath(String, @layout.TextStyle, Double, Double, Double, Double)
  AppendMath(String, @layout.TextStyle, Bool)
  UpdateMath(MathTarget, String, @layout.TextStyle)
  DeleteMath(MathTarget)
  InsertWordArt(String, String)
  InsertDiagram(DiagramSettings)
  DiagramText(String, String)
  DiagramStructure(String, String, String)
  InsertConnector(String, ConnectorEnd, ConnectorEnd)
  ConnectorEndpoints(String, ConnectorEnd, ConnectorEnd)
  Insert(String, Double, Double, Double, Double, String)
  InsertCustomShape(
    Double,
    Double,
    Double,
    Double,
    Double,
    Double,
    Array[CustomPathCommand],
    String,
  )
  InsertPlaceholder(String, Double, Double, Double, Double, String)
  Placeholder(String?, Double)
  InsertImage(Bytes, Double, Double, Double, Double)
  InsertSvgImage(Bytes, Bytes, Double, Double, Double, Double)
  InsertMedia(String, String, Bytes, Bytes, Double, Double, Double, Double)
  FillMedia(String, String, Bytes, Bytes)
  InsertExternalMedia(
    String,
    String,
    Int64,
    UInt32,
    String,
    Bytes,
    Bytes,
    Double,
    Double,
    Double,
    Double,
  )
  FillExternalMedia(String, String, Int64, UInt32, String, Bytes, Bytes)
  MediaPlayback(MediaPlaybackSettings)
  InsertTable(Int32, Int32, Double, Double, Double, Double)
  InsertChart(
    String,
    String,
    String,
    Double,
    Double,
    Double,
    Double,
    Int32?,
    String?,
  )
  ChartData(String, String, String, Int32?, String?)
  ChartWorkbook(String, String, Array[Array[String]])
  FillChart(String, String, String, Int32?, String?)
  FillTable(Int32, Int32)
  TableStructure(String)
  SplitTableCell(Int32, Int32)
  TableRowHeight(Double)
  TableColumnWidth(Double)
  TableStyle(TableStyleSettings)
  TableStyleFlags(TableStyleSettings)
  TableDirection(Bool)
  ReplaceImage(String, Bytes)
  ImageFill(Array[String], Bytes, String)
  ImageFillMode(String)
  ImageMode(String)
  ImageTile(ImageTileField)
  ImageRotateWithShape(Bool)
  ImageInsets(Array[Double])
  ImageCrop(Double, Double, Double, Double)
  ImageCropShape(String)
  ImageRecolor(Array[PictureRecolor])
  ImageFrameCrop(Array[Double])
  ImageOpacity(Double)
  GraphicEffect(String, GraphicEffectSettings?)
  Hyperlink(String, String)
  Visibility(String, String, Bool)
  Remove
  Duplicate(Double, Double)
  Rotate(Double)
  Flip(Bool)
  Layer(String)
  Align(String, String)
  Distribute(String, String)
  Group
  Ungroup
  Fill(String?)
  GradientFill(Array[@layout.GradientStop], Double, Bool)
  RadialGradientFill(Array[@layout.GradientStop])
  FillOpacity(Double)
  StrokeOpacity(Double)
  Stroke(String?, Double)
  StrokeDash(String?)
  StrokeCap(String?)
  StrokeJoin(String?, Double)
  StrokeEnd(Bool, LineEnd?)
  ShapeAdjustment(String, Double?)
  ShapeType(String)
  MergeShapes(@layout.PathBoolean)
  TextInsets(Double, Double, Double, Double)
  TextInsetsPatch(Double?, Double?, Double?, Double?)
  TextAnchor(String)
  TextWrap(Bool)
  TextFit(String)
  TextColumns(Int32, Double, Bool)
  TextColumnsPatch(Int32?, Double?, Bool?)
  TextDirection(String)
  TextRotation(Double)
  TextUpright(Bool)
  TextFormat(TextFormat)
  TextAlign(String)
  TextParagraph(ParagraphFormat)
  ClearTextFormat
  ClearParagraphFormat
}
