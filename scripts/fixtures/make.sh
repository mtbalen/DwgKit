#!/bin/zsh
# Makes the test fixtures: each drawing in source/ converted by the ODA File Converter into every DWG version DwgKit
# reads, and each DWG back into the DXF of its own version (the answer DwgKit's reading is held to). Written to
# Tests/DwgKitTests/Fixtures/<name>/<name>-<version>.dwg and .dxf.
set -euo pipefail
here=${0:A:h}
root=${here:h:h}
oda=${ODA_FILE_CONVERTER:-$HOME/Applications/ODAFileConverter.app/Contents/MacOS/ODAFileConverter}
[[ -x $oda ]] || oda=/Applications/ODAFileConverter.app/Contents/MacOS/ODAFileConverter
[[ -x $oda ]] || { print -u2 "ODA File Converter not found; set ODA_FILE_CONVERTER"; exit 1 }

# The converter writes the computer's user name into each file as "last saved by", from getpwuid, and its hardened
# runtime won't load anything to stop it. So a copy of it signed ad hoc (no hardened runtime) is run with
# neutral_user.c loaded, which gives the name as "DwgKit". The copy and the library are kept in the cache.
cache=${DWGKIT_CACHE:-$HOME/Library/Caches/DwgKit}
mkdir -p "$cache"
if [[ ! -x "$cache/ODAFileConverter.app/Contents/MacOS/ODAFileConverter" || "$oda" -nt "$cache/ODAFileConverter.app" ]]; then
    rm -rf "$cache/ODAFileConverter.app"
    cp -R "${oda:h:h:h}" "$cache/ODAFileConverter.app"
    codesign --force --deep -s - "$cache/ODAFileConverter.app" 2>/dev/null
fi
clang -dynamiclib -o "$cache/libneutraluser.dylib" "$here/neutral_user.c"
oda="$cache/ODAFileConverter.app/Contents/MacOS/ODAFileConverter"
export DYLD_INSERT_LIBRARIES="$cache/libneutraluser.dylib"

python3 -I "$here/make_source.py"

# ODA's names for the versions, and DwgKit's.
versions=(ACAD13:R13 ACAD14:R14 ACAD2000:R2000 ACAD2004:R2004 ACAD2007:R2007 ACAD2010:R2010 ACAD2013:R2013 ACAD2018:R2018)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for source in "$here"/source/*.dxf; do
    name=${source:t:r}
    out="$root/Tests/DwgKitTests/Fixtures/$name"
    rm -rf "$out"; mkdir -p "$out"
    rm -rf "$work/src"; mkdir -p "$work/src"; cp "$source" "$work/src/$name.dxf"
    for pair in $versions; do
        oda_version=${pair%%:*}; ours=${pair##*:}
        rm -rf "$work/dwg" "$work/dxf"; mkdir -p "$work/dwg" "$work/dxf"
        "$oda" "$work/src" "$work/dwg" "$oda_version" DWG 0 1 "*.dxf" >/dev/null 2>&1
        [[ -s "$work/dwg/$name.dwg" ]] || { print -u2 "no $oda_version DWG of $name"; exit 1 }
        "$oda" "$work/dwg" "$work/dxf" "$oda_version" DXF 0 1 "*.dwg" >/dev/null 2>&1
        [[ -s "$work/dxf/$name.dxf" ]] || { print -u2 "no $oda_version DXF of $name"; exit 1 }
        cp "$work/dwg/$name.dwg" "$out/$name-$ours.dwg"
        cp "$work/dxf/$name.dxf" "$out/$name-$ours.dxf"
        if LC_ALL=C grep -q -a -i -e "$USER" "$out/$name-$ours.dwg" "$out/$name-$ours.dxf"; then
            print -u2 "$name-$ours still has the user name in it"; exit 1
        fi
        print "$name-$ours: $(head -c 6 "$out/$name-$ours.dwg")"
    done
done

# Binary DXF, written by ezdxf (in a venv in the cache, made the first time).
python=$cache/venv/bin/python
if [[ ! -x $python ]]; then
    python3 -m venv "$cache/venv"
    "$cache/venv/bin/pip" -q install ezdxf
fi
"$python" -I "$here/make_binary.py" "$root/Tests/DwgKitTests/Fixtures" "$here/source/basic.dxf"
print "basic-R2018-binary, basic-R12-binary: binary DXF"
