# DwgKit

CAD drawings (.dwg, .dxf) read in Swift, with no outside libraries, for indexing, searching and previewing drawings:
each drawing's number, title and revision, its text, what changed between revisions, and a layout drawn to look at.
DocxKit's, XlsKit's and MsgKit's sibling.

**What it does**: DXF is read, text and binary, R12 to 2018, and DWG R13 to 2018 (2007's own layout too), into one
drawing model, a DWG read the same as its DXF; each sheet's text, title block and revision table are found, for a
search index; and each layout is drawn, as a PNG, a PDF (its text searchable) or SVG, to look at, in AutoCAD's SHX
fonts where the app gives their folder; and two revisions of a drawing are compared, as a person would say they
differ.

```swift
let drawing = try DwgDrawing.read(contentsOf: url)      // DWG R13 to 2018, or DXF
drawing.layers, drawing.linetypes, drawing.textStyles, drawing.dimensionStyles
drawing.blocks                                           // model space, each layout's paper space, the blocks
drawing.layouts                                          // Model, then each sheet in tab order, with its paper
drawing.entities(in: drawing.layouts[1])                 // a sheet's entities
drawing.header.point("$EXTMAX"), drawing.objects
drawing.thumbnail?.cgImage()                             // AutoCAD's thumbnail, where the file has one
drawing.summary?.title, .author, .properties             // DWGPROPS, where they're set (2004 on)
drawing.savedBy?.version                                 // what last saved it: "23.1.161.0.0" (2010 on)

drawing.text(in: layout)                                 // [DwgText]: as shown, placed, in reading order
drawing.sheets                                           // each sheet's title block: number, title, revision…
drawing.sheets[0].titleBlock?.revisions                  // its revision table, oldest first
drawing.indexRecord()                                    // all of it, Codable, for a search index

let view = drawing.view(of: layout)                      // a layout drawn: model space, or a sheet and its viewports
view.png(scale: 2), view.pdf(), view.svg()
view.draw(in: cgContext)                                 // into a view of an app
view.entity(at: point)                                   // what's under a point
drawing.view(of: layout, options: .init(fontFolders: [fonts]))  // in the SHX fonts of a folder
drawing.view(of: layout, options: .init(imageFolders: [logos])) // with the raster images found there

let changes = DwgComparison(old: p02, new: p03)          // two revisions of a drawing
changes.summary                                          // "Revision: P02 → P03", the row added, text and entities
changes.titleBlock, changes.revisionRows, changes.text, changes.entities, changes.clouds
changes.overlay()?.png()                                 // both drawn: same in grey, removed red, added green
```

- **The model**: each entity's layer, colour (by layer, by block, indexed or true), linetype, lineweight, handle and
  owner, extended data, and what it is: lines, rays, points, circles, arcs, ellipses, splines, polylines (light and
  heavy, with bulges and widths), solids and 3D faces, text, MTEXT, attributes and their definitions, block references
  with their attributes, dimensions, leaders, hatches (paths of polylines, lines, arcs, ellipses and splines, pattern
  lines, gradients), images and wipeouts, and viewports. Anything else keeps its type and groups. Geometry is as the
  file keeps it, angles in radians, so DXF and DWG come out the same.
- **Tables**: layers (on, frozen, locked, plotted), linetypes and their dashes, text styles and their fonts,
  dimension styles; blocks with their base points and flags; layouts with their paper, margins and plot settings;
  dictionaries, image definitions and records.
- **Text** in the drawing's codepage before R2007 and UTF-8 after; `\U+XXXX` read as the character it names, but in
  MTEXT and dimension text, where it's kept with their other formatting codes.
- **DWG** R13 to 2018: the file header (from 2004 decrypted, its pages found from their maps and decompressed), the
  header variables, the classes, the object map and every object, read into the groups its DXF would have, so
  they're read by the same code. A colour book's colours are read from their DBCOLOR objects; a true colour's index
  is its nearest in AutoCAD's table. What DXF says and DWG doesn't keep is worked
  out as AutoCAD does (viewport numbers, closed clip boundaries, a spline's planar flag); a spline's linear flag isn't.
  An object that can't be read is passed over with a warning. The thumbnail: a bitmap (made a whole .bmp), a metafile
  or a PNG, from a DWG's preview or a DXF's THUMBNAILIMAGE section. From 2004, the drawing's properties (title,
  subject, author, keywords, comments, revision, its own fields, when it was made and changed) where they're set, and
  from 2010 what last saved it. A drawing protected with a password is refused with `DwgError.encrypted`.
- **Text**: every TEXT, MTEXT, attribute and dimension's text a layout shows, through every block it's in, as it's
  shown (MTEXT's codes and `%%` codes read), with where it is on the sheet, in reading order.
- **Title blocks**: the drawing number, title, revision, status, date, scale, project, client and who drew, checked
  and approved it, from block attributes whose tags name them, from text beside labels that name them (title blocks
  drawn as plain text, as Revit exports them), from the revision table, and from the drawing's properties and file
  name, each with where it was found. Every sheet of a drawing with several layouts.
- **Drawing**: every entity, through blocks and viewports (clipped, scaled, turned, with their frozen layers),
  with linetypes, lineweights, hatches (fine patterns as a tint), colours by layer and block, and text placed and
  wrapped as AutoCAD places it. SHX fonts (AutoCAD's own, not on a Mac) are drawn in them, stroke by stroke, where
  the app gives their folder (`fontFolders`), and otherwise stood in for by system fonts sized to the same capitals,
  as are fonts the computer doesn't have; options for a dark background, monochrome and thin lines. Entities of
  other programs (proxies, multileaders) are drawn from the proxy graphics saved with them, their text searchable;
  raster images are drawn in their frames where the app gives the folder they're in (`imageFolders`). A PDF's text is
  text (kept unseen under SHX strokes), and only what shows.
- **Revisions compared**: title block fields and revision rows, text (added, removed, moved, changed word by word)
  and entities (added, removed, changed, moved and by how much, by layer), revision clouds and triangles and what's
  in them, a summary in a few lines, and an overlay. Entities are matched by what they draw, then by handle where
  handles were kept: Revit renumbers handles on every export, so they can't be gone by alone.
- **Damaged files** are read as far as they can be, or refused with a `DwgError`: groups outside any record are passed
  over, a section with no end doesn't swallow the next, and a file cut short anywhere is refused.

Apple's own frameworks only (Foundation; Core Graphics, Core Text and ImageIO for drawing): macOS 13 or later, iOS 16
or later.

## Fixtures

The repository holds no drawing but ones it makes. `scripts/fixtures/make_source.py` writes a small DXF whose every
value is known, and `scripts/fixtures/make.sh` has the ODA File Converter (free, from opendesign.com) convert it into
each DWG version, R13 to 2018, and each DWG back into the DXF of its own version: the converter's reading of that
DWG, which DwgKit's will be held to.

The converter writes the computer's user name into each file as "last saved by", and its hardened runtime keeps
anything from changing that. So `make.sh` runs a copy of it signed ad hoc, with `neutral_user.c` loaded to give the
name as "DwgKit", and checks no file has the real one.

## Checked against the converter

`scripts/fixtures/make.sh` also has the ODA File Converter write each fixture DWG as the DXF of its own version, and
the tests read both with DwgKit and compare them: every layer, linetype, text style, block and layout, and every
entity by handle, its layer, colour, linetype, lineweight and geometry.

## Tests

```sh
swift test
DWGKIT_CORPUS=~/drawings.txt swift test    # and the drawings a list of paths names, read where they are
```

Swift Testing. The DXF reader is tested on the fixture drawing in each version's DXF, every value it was made with
read back, on binary DXF in both its forms, and on damaged DXF (bytes changed, lines dropped, cut short). The bit
reader is tested on streams written to the spec (`Tests/DwgKitTests/BitWriter.swift`) and the
spec's own examples, and on random bytes, read as every kind of value, which must never crash. The DWG reader is tested
on the fixture in every version it reads, R13 to 2018: the same checks as the DXF's, every object the same as the converter's DXF of
it, more than 140 header variables, and damaged DWGs (bytes changed, cut short) read or refused but never crashing.
Drawing is tested on its geometry (maps, bulges, arcs, splines), MTEXT's runs, wrapping and attachment, font stand-ins, SHX fonts the tests write (shape, Unicode and big fonts, every pen code, a folder's fonts and the fixture drawn in them), made-up hatches (lines, and a tint where they're too close), and the fixture drawn: its text, its red dashed walls, monochrome and dark, each output, and what's under a point. Comparing is tested on the fixture against itself, with every handle renumbered (no changes), and edited (a line moved, text changed, an entity removed and one added, a cloud and a revision triangle added, the revision bumped: each found, and the overlay's colours), and on word differences and clouds. Text, title blocks and index records are tested on MTEXT and `%%` codes, block transforms, made-up title blocks (labels below and to the right, a revision table under its rows, file names, attribute tags) and the fixture's attribute title block in every version. Thumbnails are tested on previews put into the fixtures; properties on the fixtures (the converter sets only who
saved them and when) and on summary info written with every field. Formats are tested on the fixtures, and on the drawings `DWGKIT_CORPUS` lists where it's set.

## Licence

MIT: see `LICENSE`. Written from the Open Design Alliance's *Open Design Specification for .dwg files* and Autodesk's DXF reference,
with parts ported from [ACadSharp](https://github.com/DomCR/ACadSharp) (MIT; see `NOTICE.md`). No code from LibreDWG or
the ODA's SDK.
