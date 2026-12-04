#!/usr/bin/env python3
"""Writes the binary DXF fixtures with ezdxf: the R2018 fixture as binary DXF (two-byte group codes), and the R12
source as R12 binary DXF (one-byte group codes). Run by make.sh with the cache's Python, which has ezdxf.
"""
import sys
from pathlib import Path

import ezdxf

fixtures = Path(sys.argv[1])
source = Path(sys.argv[2])
ezdxf.readfile(str(fixtures / "basic" / "basic-R2018.dxf")).saveas(str(fixtures / "basic" / "basic-R2018-binary.dxf"), fmt="bin")
ezdxf.readfile(str(source)).saveas(str(fixtures / "basic" / "basic-R12-binary.dxf"), fmt="bin")
