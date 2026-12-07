///|
priv struct CellGrid {
  addresses : Map[String, Address]
  tiles : @tile_map.HashMap[(Int32, Int32), CellTile]
  used : Range?
}

///|
priv struct CellTile {
  columns : Map[Int32, Map[Int32, Cell]]
}

///|
fn Address::tile(self : Address) -> (Int32, Int32) {
  ((self.row - 1) / 64, (self.column - 1) / 64)
}

///|
fn CellGrid::from_cells(cells : Map[String, Cell]) -> CellGrid {
  let addresses : Map[String, Address] = Map([])
  let tiles : Map[(Int32, Int32), CellTile] = Map([])
  let mut used = None
  for name, cell in cells {
    let address = cell.address
    if cell.uses_extent() {
      used = extend_cell_extent(used, address)
    }
    addresses[name] = address
    let key = address.tile()
    let tile = tiles
      .get(key)
      .unwrap_or_else(() => {
        let tile = { columns: Map([]), }
        tiles[key] = tile
        tile
      })
    let column = tile.columns
      .get(address.column)
      .unwrap_or_else(() => {
        let column = Map([])
        tile.columns[address.column] = column
        column
      })
    column[address.row] = cell
  }
  { addresses, tiles: @tile_map.from_iter(tiles.iter()), used, }
}

///|
fn CellGrid::at_address(self : CellGrid, address : Address) -> Cell {
  self.tiles[address.tile()].columns[address.column][address.row]
}

///|
fn CellGrid::get(self : CellGrid, name : String) -> Cell? {
  self.addresses.get(name).map(address => self.at_address(address))
}

///|
#alias("_[_]")
fn CellGrid::at(self : CellGrid, name : String) -> Cell {
  self.at_address(self.addresses[name])
}

///|
fn CellGrid::contains(self : CellGrid, name : String) -> Bool {
  self.addresses.contains(name)
}

///|
fn CellGrid::length(self : CellGrid) -> Int32 {
  self.addresses.length()
}

///|
fn CellGrid::is_empty(self : CellGrid) -> Bool {
  self.addresses.is_empty()
}

///|
fn CellGrid::keys(self : CellGrid) -> Iter[String] {
  self.addresses.keys()
}

///|
fn CellGrid::values(self : CellGrid) -> Iter[Cell] {
  self.addresses.values().map(address => self.at_address(address))
}

///|
fn CellGrid::iter2(self : CellGrid) -> Iter2[String, Cell] {
  let entries = self.addresses.iter()
  Iter2(
    Iter(
      () => entries.next().map(entry => (entry.0, self.at_address(entry.1))),
      size_hint=self.length(),
    ),
  )
}

///|
fn CellGrid::replace_existing(
  self : CellGrid,
  updates : Map[String, Cell],
) -> CellGrid {
  let tiles : Map[(Int32, Int32), CellTile] = Map([])
  let columns : Map[(Int32, Int32), Map[Int32, Cell]] = Map([])
  let mut used = self.used
  let mut remeasure = false
  for _, cell in updates {
    let address = cell.address
    if cell.uses_extent() {
      used = extend_cell_extent(used, address)
    } else if self.used is Some(bounds) &&
      (
        address.row == bounds.top ||
        address.row == bounds.bottom ||
        address.column == bounds.left ||
        address.column == bounds.right
      ) &&
      self.at_address(address).uses_extent() {
      remeasure = true
    }
    let key = address.tile()
    let tile = tiles
      .get(key)
      .unwrap_or_else(() => {
        let tile = { columns: self.tiles[key].columns.copy(), }
        tiles[key] = tile
        tile
      })
    let column_key = (key.0, address.column)
    let column = columns
      .get(column_key)
      .unwrap_or_else(() => {
        let column = tile.columns[address.column].copy()
        tile.columns[address.column] = column
        columns[column_key] = column
        column
      })
    column[address.row] = cell
  }
  let mut root = self.tiles
  for key, tile in tiles {
    root = root.insert(key, tile)
  }
  let result = { ..self, tiles: root, used, }
  if remeasure {
    let used = result
      .values()
      .fold(init=None, (bounds, cell) => {
        if cell.uses_extent() {
          extend_cell_extent(bounds, cell.address)
        } else {
          bounds
        }
      })
    { ..result, used, }
  } else {
    result
  }
}

///|
fn Cell::uses_extent(self : Cell) -> Bool {
  self.value != Blank || self.formula is Some(_) || self.style != 0
}

///|
fn extend_cell_extent(bounds : Range?, address : Address) -> Range? {
  Some(
    match bounds {
      None =>
        {
          top: address.row,
          bottom: address.row,
          left: address.column,
          right: address.column,
        }
      Some(bounds) if bounds.contains(address) => bounds
      Some(bounds) =>
        {
          top: bounds.top.min(address.row),
          bottom: bounds.bottom.max(address.row),
          left: bounds.left.min(address.column),
          right: bounds.right.max(address.column),
        }
    },
  )
}

///|
fn CellGrid::changed_existing(
  self : CellGrid,
  before : CellGrid,
) -> Array[Cell]? {
  guard physical_equal(self.addresses, before.addresses) else { return None }
  let changed = []
  if physical_equal(self.tiles, before.tiles) {
    return Some(changed)
  }
  for key, tile in self.tiles {
    let old = before.tiles[key]
    if physical_equal(tile, old) {
      continue
    }
    for column, cells in tile.columns {
      let original = old.columns[column]
      if physical_equal(cells, original) {
        continue
      }
      for row, cell in cells {
        if !physical_equal(cell, original[row]) {
          changed.push(cell)
        }
      }
    }
  }
  Some(changed)
}
