///|
test "Retained FlatScene blocks relocate strings after an earlier node changes" {
  let stable : Array[@layout.PositionedPrimitive] = [
    @layout.SceneBoundary("stable"),
  ]
  fn region(color : String, extra : Bool) -> @layout.DrawingRegion {
    let commands : Array[@layout.DrawCommand] = [
      FillRect(
        { x: 0, y: 0, width: 10, height: 10, color, },
        screen_fractional=false,
      ),
    ]
    if extra {
      commands.push(
        FillRect(
          { x: 10, y: 0, width: 10, height: 10, color: "00ff00", },
          screen_fractional=false,
        ),
      )
    }
    let start = commands.length()
    commands.push(
      FillRect(
        { x: 20, y: 0, width: 10, height: 10, color: "0000ff", },
        screen_fractional=false,
      ),
    )
    {
      width: 100,
      height: 100,
      strokeRaster: IntegerStroke,
      glyphRaster: IntegerGlyphs,
      commands,
      nodes: [
        { nodeId: "changed", start: 0, end: start, },
        { nodeId: "stable", start, end: start + 1, },
      ],
    }
  }
  let sources = { "stable": stable }
  let before = [region("ff0000", false)]
  let (encoded, cache) = @layout.flat_scene_blocks(before, sources)
  assert_eq(encoded, @layout.flat_scene(before))
  let after = [region("00ffff", true)]
  let (encoded, _) = @layout.flat_scene_blocks(after, sources, previous=cache)
  assert_eq(encoded, @layout.flat_scene(after))
}
