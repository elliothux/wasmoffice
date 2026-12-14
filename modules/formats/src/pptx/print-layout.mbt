///|
pub fn Session::print_layout(
  self : Session,
  revision : Int32,
  all : Bool,
  hidden : Bool,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  paper? : PrintPaper,
) -> @layout.PositionedDocument raise @failure.Failure {
  self.check_revision(revision)
  self.check_candidate_idle()
  let pages : Array[@layout.PositionedPage] = []
  let links : Array[@layout.PageLink] = []
  let slides = (if all { self.slides } else { [self.current()] }).filter(slide => {
    !all || hidden || !slide.hidden
  })
  let placements = if paper is Some(paper) {
    paper.validate()
    let blank = () => {
      let page : @layout.PositionedPage = {
        width: paper.width,
        height: paper.height,
        primitives: [],
      }
      pages.push(page)
    }
    if paper.mode == "notes" {
      let mut units = 0
      slides.map(slide => {
        let text = self
          .read_notes(slide.tree.part)
          .map(notes => notes.text)
          .unwrap_or("")
        units += text.length()
        guard units <= 1048576 && pages.length() < 4096 else {
          @failure.reject(
            "limit-exceeded", "Presentation PDF notes exceed budget",
          )
        }
        let first = pages.length()
        blank()
        let lines = print_notes_lines(
          text,
          paper.width - 2 * paper.margin,
          probe,
          profile,
        )
        paper.notes_placement(
          first,
          self.width,
          self.height,
          lines,
          pages,
          probe,
        )
      })
    } else {
      for index in 0..<((slides.length() + paper.per_page - 1) / paper.per_page) {
        ignore(index)
        blank()
      }
      slides.mapi((index, _) => {
        paper.handout_placement(index, self.width, self.height)
      })
    }
  } else {
    []
  }
  let destinations = Map::from_array(
    slides.mapi((index, slide) => {
      let target : @layout.LinkTarget = if placements.get(index)
        is Some(placement) {
        @layout.Internal(placement.page, placement.area.x, placement.area.y)
      } else {
        @layout.Internal(index, 0, 0)
      }
      (slide.tree.part, target)
    }),
  )
  let relationships = self.relationships()
  let mut link_work = 0
  let mut primitives = pages.fold(init=0, (total, page) => {
    total + page.primitives.length()
  })
  for index, slide in slides {
    let render_approximations = Set([])
    let (page, texts, diagnostics) = paint_slide(
      slide,
      self.width,
      self.height,
      probe,
      profile,
      self.tile_sizes(slide),
      missing_glyphs=true,
      render_approximations~,
    )
    let errors = diagnostics.filter(message => {
      !slide.approximations.contains(message) &&
      !render_approximations.contains(message)
    })
    guard errors.is_empty() else {
      @failure.reject(
        "unsupported-pdf",
        errors.join("; "),
        part=slide.tree.part,
      )
    }
    let placement = placements.get(index)
    let output_index = placement.map(v => v.page).unwrap_or(index)
    let (items, work) = self.print_links(
      slide,
      texts,
      probe.font_info(),
      output_index,
      destinations,
      relationships,
      8388608 - link_work,
    )
    link_work += work
    guard items.length() <= 65536 - links.length() else {
      @failure.reject("limit-exceeded", "Presentation PDF links exceed budget")
    }
    if placement is Some(placement) {
      let target = pages[output_index]
      let old_size = target.primitives.length()
      placement.paint(page, target)
      primitives += target.primitives.length() - old_size
      links.append(
        items.map(link => {
          let r = link.rect
          let s = placement.scale
          {
            ..link,
            rect: {
              ..r,
              x: placement.area.x + r.x * s,
              y: placement.area.y + r.y * s,
              width: r.width * s,
              height: r.height * s,
            },
          }
        }),
      )
    } else {
      links.append(items)
      pages.push(page)
      primitives += page.primitives.length()
    }
    guard primitives <= 1048576 else {
      @failure.reject(
        "limit-exceeded", "Presentation PDF primitives exceed budget",
      )
    }
  }
  guard !pages.is_empty() else {
    @failure.reject("unsupported-pdf", "No slides selected for PDF")
  }
  { pages, fonts: probe.font_info(), links, }
}
