#!/usr/bin/env python3
"""Writes source/basic.dxf: a small R12 drawing whose every value is known, the source of the test fixtures.

make.sh converts it into each DWG version with the ODA File Converter, and each DWG back into the DXF of its own
version, the answer the tests hold DwgKit's reading of that DWG to.
"""
from pathlib import Path

pairs = []


def g(code, value):
    pairs.append((code, value))


def section(name):
    g(0, "SECTION")
    g(2, name)


def point(base, x, y, z=0.0):
    g(base, float(x))
    g(base + 10, float(y))
    g(base + 20, float(z))


section("HEADER")
g(9, "$ACADVER"); g(1, "AC1009")
g(9, "$DWGCODEPAGE"); g(3, "ANSI_1252")
g(9, "$LASTSAVEDBY"); g(1, "DwgKit")
g(9, "$INSBASE"); point(10, 0, 0)
g(9, "$EXTMIN"); point(10, 0, 0)
g(9, "$EXTMAX"); point(10, 420, 297)
g(0, "ENDSEC")

section("TABLES")
g(0, "TABLE"); g(2, "LTYPE"); g(70, 2)
g(0, "LTYPE"); g(2, "CONTINUOUS"); g(70, 0); g(3, "Solid line"); g(72, 65); g(73, 0); g(40, 0.0)
g(0, "LTYPE"); g(2, "DASHED"); g(70, 0); g(3, "Dashed __ __ __"); g(72, 65); g(73, 2); g(40, 9.0)
g(49, 6.0); g(49, -3.0)
g(0, "ENDTAB")
g(0, "TABLE"); g(2, "LAYER"); g(70, 3)
for name, colour, linetype in [("0", 7, "CONTINUOUS"), ("WALLS", 1, "DASHED"), ("NOTES", 3, "CONTINUOUS")]:
    g(0, "LAYER"); g(2, name); g(70, 0); g(62, colour); g(6, linetype)
g(0, "ENDTAB")
g(0, "TABLE"); g(2, "STYLE"); g(70, 1)
g(0, "STYLE"); g(2, "STANDARD"); g(70, 0); g(40, 0.0); g(41, 1.0); g(50, 0.0); g(71, 0); g(42, 2.5)
g(3, "txt"); g(4, "")
g(0, "ENDTAB")
g(0, "ENDSEC")

section("BLOCKS")
g(0, "BLOCK"); g(8, "0"); g(2, "TITLE"); g(70, 2); point(10, 0, 0); g(3, "TITLE")
for x1, y1, x2, y2 in [(0, 0, 180, 0), (180, 0, 180, 40), (180, 40, 0, 40), (0, 40, 0, 0)]:
    g(0, "LINE"); g(8, "0"); point(10, x1, y1); point(11, x2, y2)
for tag, prompt, y in [("DWG_NO", "Drawing number", 25), ("REV", "Revision", 10)]:
    g(0, "ATTDEF"); g(8, "0"); point(10, 5, y); g(40, 5.0); g(1, ""); g(3, prompt); g(2, tag); g(70, 0)
g(0, "ENDBLK"); g(8, "0")
g(0, "ENDSEC")

section("ENTITIES")
g(0, "LINE"); g(8, "WALLS"); point(10, 10, 10); point(11, 410, 10)
g(0, "CIRCLE"); g(8, "WALLS"); point(10, 100, 150); g(40, 50.0)
g(0, "ARC"); g(8, "WALLS"); point(10, 250, 150); g(40, 40.0); g(50, 0.0); g(51, 90.0)
g(0, "TEXT"); g(8, "NOTES"); point(10, 20, 260); g(40, 7.0); g(1, "DwgKit fixture ± °")
g(0, "POLYLINE"); g(8, "NOTES"); g(66, 1); point(10, 0, 0); g(70, 1)
for x, y in [(300, 200), (380, 200), (380, 260), (300, 260)]:
    g(0, "VERTEX"); g(8, "NOTES"); point(10, x, y)
g(0, "SEQEND"); g(8, "NOTES")
g(0, "INSERT"); g(8, "0"); g(66, 1); g(2, "TITLE"); point(10, 230, 20)
for tag, value, y in [("DWG_NO", "A-100", 45), ("REV", "P02", 30)]:
    g(0, "ATTRIB"); g(8, "0"); point(10, 235, y); g(40, 5.0); g(1, value); g(2, tag); g(70, 0)
g(0, "SEQEND"); g(8, "0")
g(0, "ENDSEC")
g(0, "EOF")

out = Path(__file__).resolve().parent / "source" / "basic.dxf"
out.parent.mkdir(exist_ok=True)
with open(out, "w", encoding="cp1252", newline="\r\n") as f:
    for code, value in pairs:
        f.write(f"{code:>3}\n{value}\n")
