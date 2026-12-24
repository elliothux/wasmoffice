///|
fn is_ws_grapheme(g : String) -> Bool {
  g == " " || g == "\t" || g == "\n" || g == "\r" || g == "\u00a0"
}

///|
fn coalesce_tiny_text_gaps(
  raw : Array[AlignStep],
  lg : Array[String],
  rg : Array[String],
) -> Array[AlignStep] {
  let out : Array[AlignStep] = []
  let mut i = 0
  while i < raw.length() {
    match raw[i] {
      Gap(l0, l1, r0, r1, u1) => {
        let mut cur_l1 = l1
        let mut cur_r1 = r1
        let mut cur_u = u1
        let mut j = i + 1
        while j + 1 < raw.length() {
          match (raw[j], raw[j + 1]) {
            (Match(ml, mr), Gap(_, nl1, _, nr1, nu)) if ml == cur_l1 &&
              mr == cur_r1 &&
              ml < lg.length() &&
              mr < rg.length() &&
              !is_ws_grapheme(lg[ml]) &&
              lg[ml].length() == 1 &&
              (nl1 > ml || nr1 > mr) => {
              cur_l1 = nl1
              cur_r1 = nr1
              cur_u = cur_u || nu
              j += 2
            }
            _ => break
          }
        }
        out.push(Gap(l0, cur_l1, r0, cur_r1, cur_u))
        i = j
      }
      step => {
        out.push(step)
        i += 1
      }
    }
  }
  out
}
