import Foundation

// The header's variables, in the order a DWG keeps them, R13 to 2018. Translated from ACadSharp's DwgHeaderReader
// (see NOTICE.md): each variable is kept under its DXF name with the group codes DXF writes it with, and the handles
// of the tables, dictionaries and model and paper space are kept as pointers.

extension DwgHeaderReader {
    mutating func readVariables(_ s: inout DwgStreams) throws {
        //R2013+:
        if s.version >= .r2013 {
            //BLL : Variabele REQUIREDVERSIONS, default value 0, read only.
            set("$REQUIREDVERSIONS", [160], Int64(bitPattern: try s.main.bitLongLong()))
        }
        //Common:
        //BD : Unknown, default value 412148564080.0
        _ = try s.main.bitDouble()
        //BD: Unknown, default value 1.0
        _ = try s.main.bitDouble()
        //BD: Unknown, default value 1.0
        _ = try s.main.bitDouble()
        //BD: Unknown, default value 1.0
        _ = try s.main.bitDouble()
        //TV: Unknown text string, default "m"
        _ = try s.text()
        //TV: Unknown text string, default ""
        _ = try s.text()  // unknowntv
        //TV: Unknown text string, default ""
        _ = try s.text()  // unknowntv
        //TV: Unknown text string, default ""
        _ = try s.text()  // unknowntv
        //BL : Unknown long, default value 24L
        _ = try s.main.bitLong()
        //BL: Unknown long, default value 0L;
        _ = try s.main.bitLong()  // unknownbl
        //R13-R14 Only:
        if s.version <= .r14 {
            //BS : Unknown short, default value 0
            _ = try s.main.bitShort()
        }
        //Pre-2004 Only:
        if s.version < .r2004 {
            //H : Handle of the current viewport entity header (hard pointer)
            pointers["CURRENT_VIEWPORT_ENTITY_HEADER"] = try s.handle()
        }
        //Common:
        //B: DIMASO
        set("$DIMASO", [70], try s.main.bit())
        //B: DIMSHO
        set("$DIMSHO", [70], try s.main.bit())
        //R13-R14 Only:
        if s.version <= .r14 {
            //B : DIMSAV Undocumented.
            _ = try s.main.bit()  // DIMSAV
        }
        //Common:
        //B: PLINEGEN
        set("$PLINEGEN", [70], try s.main.bit())
        //B : ORTHOMODE
        set("$ORTHOMODE", [70], try s.main.bit())
        //B: REGENMODE
        set("$REGENMODE", [70], try s.main.bit())
        //B : FILLMODE
        set("$FILLMODE", [70], try s.main.bit())
        //B : QTEXTMODE
        set("$QTEXTMODE", [70], try s.main.bit())
        //B : PSLTSCALE
        set("$PSLTSCALE", [70], try s.main.bitAsShort())
        //B : LIMCHECK
        set("$LIMCHECK", [70], try s.main.bit())
        //R13-R14 Only (stored in registry from R15 onwards):
        if s.version <= .r14 {
            //B : BLIPMODE
            set("$BLIPMODE", [70], try s.main.bit())
        }
        //R2004+:
        if s.version >= .r2004 {
            //B : Undocumented
            _ = try s.main.bit()
        }
        //Common:
        //B: USRTIMER(User timer on / off).
        set("$USRTIMER", [70], try s.main.bit())
        //B : SKPOLY
        set("$SKPOLY", [70], try s.main.bit())
        //B : ANGDIR
        set("$ANGDIR", [70], try s.main.bitAsShort())
        //B : SPLFRAME
        set("$SPLFRAME", [70], try s.main.bit())
        //R13-R14 Only (stored in registry from R15 onwards):
        if s.version <= .r14 {
            //B : ATTREQ
            _ = try s.main.bit()
            //B : ATTDIA
            _ = try s.main.bit()
        }
        //Common:
        //B: MIRRTEXT
        set("$MIRRTEXT", [70], try s.main.bit())
        //B : WORLDVIEW
        set("$WORLDVIEW", [70], try s.main.bit())
        //R13 - R14 Only:
        if s.version <= .r14 {
            //B: WIREFRAME Undocumented.
            _ = try s.main.bit()
        }
        //Common:
        //B: TILEMODE
        set("$TILEMODE", [70], try s.main.bit())
        //B : PLIMCHECK
        set("$PLIMCHECK", [70], try s.main.bit())
        //B : VISRETAIN
        set("$VISRETAIN", [70], try s.main.bit())
        //R13 - R14 Only(stored in registry from R15 onwards):
        if s.version <= .r14 {
            //B : DELOBJ
            _ = try s.main.bit()
        }
        //Common:
        //B: DISPSILH
        set("$DISPSILH", [70], try s.main.bit())
        //B : PELLIPSE(not present in DXF)
        set("$PELLIPSE", [70], try s.main.bit())
        //BS: PROXYGRAPHICS
        set("$PROXYGRAPHICS", [70], try s.main.bitShortAsBool())
        //R13-R14 Only (stored in registry from R15 onwards):
        if s.version <= .r14 {
            //BS : DRAGMODE
            _ = try s.main.bitShort()
        }
        //Common:
        //BS: TREEDEPTH
        set("$TREEDEPTH", [70], try s.main.bitShort())
        //BS : LUNITS
        set("$LUNITS", [70], try s.main.bitShort())
        //BS : LUPREC
        let linearUnitPrecision = try s.main.bitShort()
        do {  // ACadSharp checks linearUnitPrecision >= 0 && linearUnitPrecision <= 8; the value is kept as it is
            set("$LUPREC", [70], linearUnitPrecision)
        }
        //BS : AUNITS
        set("$AUNITS", [70], try s.main.bitShort())
        //BS : AUPREC
        let angularUnitPrecision = try s.main.bitShort()
        do {  // ACadSharp checks angularUnitPrecision >= 0 && angularUnitPrecision <= 8; the value is kept as it is
            set("$AUPREC", [70], angularUnitPrecision)
        }
        //R13 - R14 Only Only(stored in registry from R15 onwards):
        if s.version <= .r14 {
            //BS: OSMODE
            set("$OSMODE", [70], try s.main.bitShort())
        }
        //Common:
        //BS: ATTMODE
        set("$ATTMODE", [70], try s.main.bitShort())
        //R13 - R14 Only Only(stored in registry from R15 onwards):
        if s.version <= .r14 {
            //BS: COORDS
            _ = try s.main.bitShort()
        }
        //Common:
        //BS: PDMODE
        set("$PDMODE", [70], try s.main.bitShort())
        //R13 - R14 Only Only(stored in registry from R15 onwards):
        if s.version <= .r14 {
            //BS: PICKSTYLE
            _ = try s.main.bitShort()
        }
        //R2004 +:
        if s.version >= .r2004 {
            //BL: Unknown
            _ = try s.main.bitLong()
            //BL: Unknown
            _ = try s.main.bitLong()
            //BL: Unknown
            _ = try s.main.bitLong()
        }
        //Common:
        //BS : USERI1
        set("$USERI1", [70], try s.main.bitShort())
        //BS : USERI2
        set("$USERI2", [70], try s.main.bitShort())
        //BS : USERI3
        set("$USERI3", [70], try s.main.bitShort())
        //BS : USERI4
        set("$USERI4", [70], try s.main.bitShort())
        //BS : USERI5
        set("$USERI5", [70], try s.main.bitShort())
        //BS: SPLINESEGS
        set("$SPLINESEGS", [70], try s.main.bitShort())
        //BS : SURFU
        set("$SURFU", [70], try s.main.bitShort())
        //BS : SURFV
        set("$SURFV", [70], try s.main.bitShort())
        //BS : SURFTYPE
        set("$SURFTYPE", [70], try s.main.bitShort())
        //BS : SURFTAB1
        set("$SURFTAB1", [70], try s.main.bitShort())
        //BS : SURFTAB2
        set("$SURFTAB2", [70], try s.main.bitShort())
        //BS : SPLINETYPE
        set("$SPLINETYPE", [70], try s.main.bitShort())
        //BS : SHADEDGE
        set("$SHADEDGE", [70], try s.main.bitShort())
        //BS : SHADEDIF
        set("$SHADEDIF", [70], try s.main.bitShort())
        //BS: UNITMODE
        set("$UNITMODE", [70], try s.main.bitShort())
        //BS : MAXACTVP
        set("$MAXACTVP", [70], try s.main.bitShort())
        //BS : ISOLINES
        let surfaceIsoLineCount = try s.main.bitShort()
        do {  // ACadSharp checks surfaceIsoLineCount >= 0 && surfaceIsoLineCount <= 2047; the value is kept as it is
            set("$ISOLINES", [70], surfaceIsoLineCount)
        }
        //BS : CMLJUST
        set("$CMLJUST", [70], try s.main.bitShort())
        //BS : TEXTQLTY
        let textQuality = try s.main.bitShort()
        do {  // ACadSharp checks textQuality >= 0 && textQuality <= 100; the value is kept as it is
            set("$TEXTQLTY", [70], textQuality)
        }
        //BD : LTSCALE
        set("$LTSCALE", [40], try s.main.bitDouble())
        //BD : TEXTSIZE
        set("$TEXTSIZE", [40], try s.main.bitDouble())
        //BD : TRACEWID
        set("$TRACEWID", [40], try s.main.bitDouble())
        //BD : SKETCHINC
        set("$SKETCHINC", [40], try s.main.bitDouble())
        //BD : FILLETRAD
        set("$FILLETRAD", [40], try s.main.bitDouble())
        //BD : THICKNESS
        set("$THICKNESS", [40], try s.main.bitDouble())
        //BD : ANGBASE
        set("$ANGBASE", [50], try s.main.bitDouble())
        //BD : PDSIZE
        set("$PDSIZE", [40], try s.main.bitDouble())
        //BD : PLINEWID
        set("$PLINEWID", [40], try s.main.bitDouble())
        //BD : USERR1
        set("$USERR1", [40], try s.main.bitDouble())
        //BD : USERR2
        set("$USERR2", [40], try s.main.bitDouble())
        //BD : USERR3
        set("$USERR3", [40], try s.main.bitDouble())
        //BD : USERR4
        set("$USERR4", [40], try s.main.bitDouble())
        //BD : USERR5
        set("$USERR5", [40], try s.main.bitDouble())
        //BD : CHAMFERA
        set("$CHAMFERA", [40], try s.main.bitDouble())
        //BD : CHAMFERB
        set("$CHAMFERB", [40], try s.main.bitDouble())
        //BD : CHAMFERC
        set("$CHAMFERC", [40], try s.main.bitDouble())
        //BD : CHAMFERD
        set("$CHAMFERD", [40], try s.main.bitDouble())
        //BD : FACETRES
        let facetResolution = try s.main.bitDouble()
        do {  // ACadSharp checks facetResolution > 0 && facetResolution <= 10; the value is kept as it is
            set("$FACETRES", [40], facetResolution)
        }
        //BD : CMLSCALE
        set("$CMLSCALE", [40], try s.main.bitDouble())
        //BD : CELTSCALE
        set("$CELTSCALE", [40], try s.main.bitDouble())
        //TV: MENUNAME
        set("$MENU", [1], try s.text())
        //Common:
        //BL: TDCREATE(Julian day)
        //BL: TDCREATE(Milliseconds into the day)
        set("$TDCREATE", [40], try s.main.julianDate())
        //BL: TDUPDATE(Julian day)
        //BL: TDUPDATE(Milliseconds into the day)
        set("$TDUPDATE", [40], try s.main.julianDate())
        //R2004 +:
        if s.version >= .r2004 {
            //BL : Unknown
            _ = try s.main.bitLong()
            //BL : Unknown
            _ = try s.main.bitLong()
            //BL : Unknown
            _ = try s.main.bitLong()
        }
        //Common:
        //BL: TDINDWG(Days)
        //BL: TDINDWG(Milliseconds into the day)
        set("$TDINDWG", [40], try s.main.julianDate())
        //BL: TDUSRTIMER(Days)
        //BL: TDUSRTIMER(Milliseconds into the day)
        set("$TDUSRTIMER", [40], try s.main.julianDate())
        //CMC : CECOLOR
        set("$CECOLOR", [62], try s.cmColor())
        //H : HANDSEED The next handle, with an 8-bit length specifier preceding the handle
        //bytes (standard hex handle form) (code 0). The HANDSEED is not part of the handle
        //stream, but of the normal data stream (relevant for R21 and later).
        setHandle("$HANDSEED", 5, try s.main.handle().value)
        //H : CLAYER (hard pointer)
        pointers["CLAYER"] = try s.handle()
        //H: TEXTSTYLE(hard pointer)
        pointers["TEXTSTYLE"] = try s.handle()
        //H: CELTYPE(hard pointer)
        pointers["CELTYPE"] = try s.handle()
        //R2007 + Only:
        if s.version >= .r2007 {
            //H: CMATERIAL(hard pointer)
            pointers["CMATERIAL"] = try s.handle()
        }
        //Common:
        //H: DIMSTYLE (hard pointer)
        pointers["DIMSTYLE"] = try s.handle()
        //H: CMLSTYLE (hard pointer)
        pointers["CMLSTYLE"] = try s.handle()
        //R2000+ Only:
        if s.version >= .r2000 {
            //BD: PSVPSCALE
            set("$PSVPSCALE", [40], try s.main.bitDouble())
        }
        //Common:
        //3BD: INSBASE(PSPACE)
        set("$PINSBASE", [10, 20, 30], try s.main.point3BD())
        //3BD: EXTMIN(PSPACE)
        set("$PEXTMIN", [10, 20, 30], try s.main.point3BD())
        //3BD: EXTMAX(PSPACE)
        set("$PEXTMAX", [10, 20, 30], try s.main.point3BD())
        //2RD: LIMMIN(PSPACE)
        set("$PLIMMIN", [10, 20], try s.main.point2RD())
        //2RD: LIMMAX(PSPACE)
        set("$PLIMMAX", [10, 20], try s.main.point2RD())
        //BD: ELEVATION(PSPACE)
        set("$PELEVATION", [40], try s.main.bitDouble())
        //3BD: UCSORG(PSPACE)
        set("$PUCSORG", [10, 20, 30], try s.main.point3BD())
        //3BD: UCSXDIR(PSPACE)
        set("$PUCSXDIR", [10, 20, 30], try s.main.point3BD())
        //3BD: UCSYDIR(PSPACE)
        set("$PUCSYDIR", [10, 20, 30], try s.main.point3BD())
        //H: UCSNAME (PSPACE) (hard pointer)
        pointers["UCSNAME_PSPACE"] = try s.handle()
        //R2000+ Only:
        if s.version >= .r2000 {
            //H : PUCSORTHOREF (hard pointer)
            pointers["PUCSORTHOREF"] = try s.handle()
            //BS : PUCSORTHOVIEW	??
            _ = try s.main.bitShort()
            //H: PUCSBASE(hard pointer)
            pointers["PUCSBASE"] = try s.handle()
            //3BD: PUCSORGTOP
            set("$PUCSORGTOP", [10, 20, 30], try s.main.point3BD())
            //3BD: PUCSORGBOTTOM
            set("$PUCSORGBOTTOM", [10, 20, 30], try s.main.point3BD())
            //3BD: PUCSORGLEFT
            set("$PUCSORGLEFT", [10, 20, 30], try s.main.point3BD())
            //3BD: PUCSORGRIGHT
            set("$PUCSORGRIGHT", [10, 20, 30], try s.main.point3BD())
            //3BD: PUCSORGFRONT
            set("$PUCSORGFRONT", [10, 20, 30], try s.main.point3BD())
            //3BD: PUCSORGBACK
            set("$PUCSORGBACK", [10, 20, 30], try s.main.point3BD())
        }
        //Common:
        //3BD: INSBASE(MSPACE)
        set("$INSBASE", [10, 20, 30], try s.main.point3BD())
        //3BD: EXTMIN(MSPACE)
        set("$EXTMIN", [10, 20, 30], try s.main.point3BD())
        //3BD: EXTMAX(MSPACE)
        set("$EXTMAX", [10, 20, 30], try s.main.point3BD())
        //2RD: LIMMIN(MSPACE)
        set("$LIMMIN", [10, 20], try s.main.point2RD())
        //2RD: LIMMAX(MSPACE)
        set("$LIMMAX", [10, 20], try s.main.point2RD())
        //BD: ELEVATION(MSPACE)
        set("$ELEVATION", [40], try s.main.bitDouble())
        //3BD: UCSORG(MSPACE)
        set("$UCSORG", [10, 20, 30], try s.main.point3BD())
        //3BD: UCSXDIR(MSPACE)
        set("$UCSXDIR", [10, 20, 30], try s.main.point3BD())
        //3BD: UCSYDIR(MSPACE)
        set("$UCSYDIR", [10, 20, 30], try s.main.point3BD())
        //H: UCSNAME(MSPACE)(hard pointer)
        pointers["UCSNAME_MSPACE"] = try s.handle()
        //R2000 + Only:
        if s.version >= .r2000 {
            //H: UCSORTHOREF(hard pointer)
            pointers["UCSORTHOREF"] = try s.handle()
            //BS: UCSORTHOVIEW	??
            _ = try s.main.bitShort()
            //H : UCSBASE(hard pointer)
            pointers["UCSBASE"] = try s.handle()
            //3BD: UCSORGTOP
            set("$UCSORGTOP", [10, 20, 30], try s.main.point3BD())
            //3BD: UCSORGBOTTOM
            set("$UCSORGBOTTOM", [10, 20, 30], try s.main.point3BD())
            //3BD: UCSORGLEFT
            set("$UCSORGLEFT", [10, 20, 30], try s.main.point3BD())
            //3BD: UCSORGRIGHT
            set("$UCSORGRIGHT", [10, 20, 30], try s.main.point3BD())
            //3BD: UCSORGFRONT
            set("$UCSORGFRONT", [10, 20, 30], try s.main.point3BD())
            //3BD: UCSORGBACK
            set("$UCSORGBACK", [10, 20, 30], try s.main.point3BD())
            //TV : DIMPOST
            set("$DIMPOST", [1], try s.text())
            //TV : DIMAPOST
            set("$DIMAPOST", [1], try s.text())
        }
        //R13-R14 Only:
        if s.version <= .r14 {
            //B: DIMTOL
            set("$DIMTOL", [70], try s.main.bit())
            //B : DIMLIM
            set("$DIMLIM", [70], try s.main.bit())
            //B : DIMTIH
            set("$DIMTIH", [70], try s.main.bit())
            //B : DIMTOH
            set("$DIMTOH", [70], try s.main.bit())
            //B : DIMSE1
            set("$DIMSE1", [70], try s.main.bit())
            //B : DIMSE2
            set("$DIMSE2", [70], try s.main.bit())
            //B : DIMALT
            set("$DIMALT", [70], try s.main.bit())
            //B : DIMTOFL
            set("$DIMTOFL", [70], try s.main.bit())
            //B : DIMSAH
            set("$DIMSAH", [70], try s.main.bit())
            //B : DIMTIX
            set("$DIMTIX", [70], try s.main.bit())
            //B : DIMSOXD
            set("$DIMSOXD", [70], try s.main.bit())
            //RC : DIMALTD
            set("$DIMALTD", [70], try s.main.rawByte())
            //RC : DIMZIN
            set("$DIMZIN", [70], try s.main.rawByte())
            //B : DIMSD1
            set("$DIMSD1", [70], try s.main.bit())
            //B : DIMSD2
            set("$DIMSD2", [70], try s.main.bit())
            //RC : DIMTOLJ
            set("$DIMTOLJ", [70], try s.main.rawByte())
            //RC : DIMJUST
            set("$DIMJUST", [70], try s.main.rawByte())
            //RC : DIMFIT
            set("$DIMFIT", [70], try s.main.rawByte())
            //B : DIMUPT
            set("$DIMUPT", [70], try s.main.bit())
            //RC : DIMTZIN
            set("$DIMTZIN", [70], try s.main.rawByte())
            //RC: DIMALTZ
            set("$DIMALTZ", [70], try s.main.rawByte())
            //RC : DIMALTTZ
            set("$DIMALTTZ", [70], try s.main.rawByte())
            //RC : DIMTAD
            set("$DIMTAD", [70], try s.main.rawByte())
            //BS : DIMUNIT
            set("$DIMUNIT", [70], try s.main.bitShort())
            //BS : DIMAUNIT
            set("$DIMADEC", [70], try s.main.bitShort())
            //BS : DIMDEC
            set("$DIMDEC", [70], try s.main.bitShort())
            //BS : DIMTDEC
            set("$DIMTDEC", [70], try s.main.bitShort())
            //BS : DIMALTU
            set("$DIMALTU", [70], try s.main.bitShort())
            //BS : DIMALTTD
            set("$DIMALTTD", [70], try s.main.bitShort())
            //H : DIMTXSTY(hard pointer)
            pointers["DIMTXSTY"] = try s.handle()
        }
        //Common:
        //BD: DIMSCALE
        set("$DIMSCALE", [40], try s.main.bitDouble())
        //BD : DIMASZ
        set("$DIMASZ", [40], try s.main.bitDouble())
        //BD : DIMEXO
        set("$DIMEXO", [40], try s.main.bitDouble())
        //BD : DIMDLI
        set("$DIMDLI", [40], try s.main.bitDouble())
        //BD : DIMEXE
        set("$DIMEXE", [40], try s.main.bitDouble())
        //BD : DIMRND
        set("$DIMRND", [40], try s.main.bitDouble())
        //BD : DIMDLE
        set("$DIMDLE", [40], try s.main.bitDouble())
        //BD : DIMTP
        set("$DIMTP", [40], try s.main.bitDouble())
        //BD : DIMTM
        set("$DIMTM", [40], try s.main.bitDouble())
        //R2007 + Only:
        if s.version >= .r2007 {
            //BD: DIMFXL
            set("$DIMFXL", [40], try s.main.bitDouble())
            //BD : DIMJOGANG
            let dimensionJoggedRadiusDimensionTransverseSegmentAngle = try s.main.bitDouble()
            
            do {  // ACadSharp checks rounded > MathHelper.DegToRad(5) && rounded < MathHelper.HalfPI; the value is kept as it is
                set("$DIMJOGANG", [40], dimensionJoggedRadiusDimensionTransverseSegmentAngle)
            }
            //BS : DIMTFILL
            set("$DIMTFILL", [70], try s.main.bitShort())
            //CMC : DIMTFILLCLR
            // DXF writes its index alone, as group 70.
            set("$DIMTFILLCLR", [70], Int(try s.cmColor().index))
        }
        //R2000 + Only:
        if s.version >= .r2000 {
            //B: DIMTOL
            set("$DIMTOL", [70], try s.main.bit())
            //B : DIMLIM
            set("$DIMLIM", [70], try s.main.bit())
            //B : DIMTIH
            set("$DIMTIH", [70], try s.main.bit())
            //B : DIMTOH
            set("$DIMTOH", [70], try s.main.bit())
            //B : DIMSE1
            set("$DIMSE1", [70], try s.main.bit())
            //B : DIMSE2
            set("$DIMSE2", [70], try s.main.bit())
            //BS : DIMTAD
            set("$DIMTAD", [70], try s.main.bitShort())
            //BS : DIMZIN
            set("$DIMZIN", [70], try s.main.bitShort())
            //BS : DIMAZIN
            set("$DIMAZIN", [70], try s.main.bitShort())
        }
        //R2007 + Only:
        if s.version >= .r2007 {
            //BS: DIMARCSYM
            set("$DIMARCSYM", [70], try s.main.bitShort())
        }
        //Common:
        //BD: DIMTXT
        set("$DIMTXT", [40], try s.main.bitDouble())
        //BD : DIMCEN
        set("$DIMCEN", [40], try s.main.bitDouble())
        //BD: DIMTSZ
        set("$DIMTSZ", [40], try s.main.bitDouble())
        //BD : DIMALTF
        set("$DIMALTF", [40], try s.main.bitDouble())
        //BD : DIMLFAC
        set("$DIMLFAC", [40], try s.main.bitDouble())
        //BD : DIMTVP
        set("$DIMTVP", [40], try s.main.bitDouble())
        //BD : DIMTFAC
        set("$DIMTFAC", [40], try s.main.bitDouble())
        //BD : DIMGAP
        set("$DIMGAP", [40], try s.main.bitDouble())
        //R13 - R14 Only:
        if s.version <= .r14 {
            //T: DIMPOST
            set("$DIMPOST", [1], try s.text())
            //T : DIMAPOST
            set("$DIMAPOST", [1], try s.text())
            //T : DIMBLK
            set("$DIMBLK", [1], try s.text())
            //T : DIMBLK1
            set("$DIMBLK1", [1], try s.text())
            //T : DIMBLK2
            set("$DIMBLK2", [1], try s.text())
        }
        //R2000 + Only:
        if s.version >= .r2000 {
            //BD: DIMALTRND
            set("$DIMALTRND", [40], try s.main.bitDouble())
            //B : DIMALT
            set("$DIMALT", [70], try s.main.bit())
            //BS : DIMALTD
            set("$DIMALTD", [70], try s.main.bitShort())
            //B : DIMTOFL
            set("$DIMTOFL", [70], try s.main.bit())
            //B : DIMSAH
            set("$DIMSAH", [70], try s.main.bit())
            //B : DIMTIX
            set("$DIMTIX", [70], try s.main.bit())
            //B : DIMSOXD
            set("$DIMSOXD", [70], try s.main.bit())
        }
        //Common:
        //CMC: DIMCLRD
        set("$DIMCLRD", [70], try s.cmColor())
        //CMC : DIMCLRE
        set("$DIMCLRE", [70], try s.cmColor())
        //CMC : DIMCLRT
        set("$DIMCLRT", [70], try s.cmColor())
        //R2000 + Only:
        if s.version >= .r2000 {
            //BS: DIMADEC
            set("$DIMADEC", [70], try s.main.bitShort())
            //BS : DIMDEC
            set("$DIMDEC", [70], try s.main.bitShort())
            //BS : DIMTDEC
            set("$DIMTDEC", [70], try s.main.bitShort())
            //BS : DIMALTU
            set("$DIMALTU", [70], try s.main.bitShort())
            //BS : DIMALTTD
            set("$DIMALTTD", [70], try s.main.bitShort())
            //BS : DIMAUNIT
            set("$DIMAUNIT", [70], try s.main.bitShort())
            //BS : DIMFRAC
            set("$DIMFRAC", [70], try s.main.bitShort())
            //BS : DIMLUNIT
            set("$DIMLUNIT", [70], try s.main.bitShort())
            //BS : DIMDSEP
            set("$DIMDSEP", [70], try s.main.bitShort())
            //BS : DIMTMOVE
            set("$DIMTMOVE", [70], try s.main.bitShort())
            //BS : DIMJUST
            set("$DIMJUST", [70], try s.main.bitShort())
            //B : DIMSD1
            set("$DIMSE1", [70], try s.main.bit())
            //B : DIMSD2
            set("$DIMSE2", [70], try s.main.bit())
            //BS : DIMTOLJ
            set("$DIMTOLJ", [70], try s.main.bitShort())
            //BS : DIMTZIN
            set("$DIMTZIN", [70], try s.main.bitShort())
            //BS: DIMALTZ
            set("$DIMALTZ", [70], try s.main.bitShort())
            //BS : DIMALTTZ
            set("$DIMALTTZ", [70], try s.main.bitShort())
            //B : DIMUPT
            set("$DIMUPT", [70], try s.main.bit())
            //BS : DIMATFIT
            set("$DIMATFIT", [70], try s.main.bitShort())
        }
        //R2007 + Only:
        if s.version >= .r2007 {
            //B: DIMFXLON
            set("$DIMFXLON", [70], try s.main.bit())
        }
        //R2010 + Only:
        if s.version >= .r2010 {
            //B: DIMTXTDIRECTION
            set("$DIMTXTDIRECTION", [70], try s.main.bitAsShort())
            //BD : DIMALTMZF
            set("$DIMALTMZF", [40], try s.main.bitDouble())
            //T : DIMALTMZS
            set("$DIMALTMZS", [6], try s.text())
            //BD : DIMMZF
            set("$DIMMZF", [40], try s.main.bitDouble())
            //T : DIMMZS
            set("$DIMMZS", [6], try s.text())
        }
        //R2000 + Only:
        if s.version >= .r2000 {
            //H: DIMTXSTY(hard pointer)
            pointers["DIMTXSTY"] = try s.handle()
            //H: DIMLDRBLK(hard pointer)
            pointers["DIMLDRBLK"] = try s.handle()
            //H: DIMBLK(hard pointer)
            pointers["DIMBLK"] = try s.handle()
            //H: DIMBLK1(hard pointer)
            pointers["DIMBLK1"] = try s.handle()
            //H: DIMBLK2(hard pointer)
            pointers["DIMBLK2"] = try s.handle()
        }
        //R2007+ Only:
        if s.version >= .r2007 {
            //H : DIMLTYPE (hard pointer)
            pointers["DIMLTYPE"] = try s.handle()
            //H: DIMLTEX1(hard pointer)
            pointers["DIMLTEX1"] = try s.handle()
            //H: DIMLTEX2(hard pointer)
            pointers["DIMLTEX2"] = try s.handle()
        }
        //R2000+ Only:
        if s.version >= .r2000 {
            //BS: DIMLWD
            set("$DIMLWD", [70], try s.main.bitShort())
            //BS : DIMLWE
            set("$DIMLWE", [70], try s.main.bitShort())
        }
        //H: BLOCK CONTROL OBJECT(hard owner)
        pointers["BLOCK_CONTROL_OBJECT"] = try s.handle()
        //H: LAYER CONTROL OBJECT(hard owner)
        pointers["LAYER_CONTROL_OBJECT"] = try s.handle()
        //H: STYLE CONTROL OBJECT(hard owner)
        pointers["STYLE_CONTROL_OBJECT"] = try s.handle()
        //H: LINETYPE CONTROL OBJECT(hard owner)
        pointers["LINETYPE_CONTROL_OBJECT"] = try s.handle()
        //H: VIEW CONTROL OBJECT(hard owner)
        pointers["VIEW_CONTROL_OBJECT"] = try s.handle()
        //H: UCS CONTROL OBJECT(hard owner)
        pointers["UCS_CONTROL_OBJECT"] = try s.handle()
        //H: VPORT CONTROL OBJECT(hard owner)
        pointers["VPORT_CONTROL_OBJECT"] = try s.handle()
        //H: APPID CONTROL OBJECT(hard owner)
        pointers["APPID_CONTROL_OBJECT"] = try s.handle()
        //H: DIMSTYLE CONTROL OBJECT(hard owner)
        pointers["DIMSTYLE_CONTROL_OBJECT"] = try s.handle()
        //R13 - R15 Only:
        if s.version <= .r2000 {
            //H: VIEWPORT ENTITY HEADER CONTROL OBJECT(hard owner)
            pointers["VIEWPORT_ENTITY_HEADER_CONTROL_OBJECT"] = try s.handle()
        }
        //Common:
        //H: DICTIONARY(ACAD_GROUP)(hard pointer)
        pointers["DICTIONARY_ACAD_GROUP"] = try s.handle()
        //H: DICTIONARY(ACAD_MLINESTYLE)(hard pointer)
        pointers["DICTIONARY_ACAD_MLINESTYLE"] = try s.handle()
        //H : DICTIONARY (NAMED OBJECTS) (hard owner)
        pointers["DICTIONARY_NAMED_OBJECTS"] = try s.handle()
        //R2000+ Only:
        if s.version >= .r2000 {
            //BS: TSTACKALIGN, default = 1(not present in DXF)
            _ = try s.main.bitShort()  // StackedTextAlignment
            //BS: TSTACKSIZE, default = 70(not present in DXF)
            _ = try s.main.bitShort()  // StackedTextSizePercentage
            //TV: HYPERLINKBASE
            set("$HYPERLINKBASE", [1], try s.text())
            //TV : STYLESHEET
            set("$STYLESHEET", [1], try s.text())
            //H : DICTIONARY(LAYOUTS)(hard pointer)
            pointers["DICTIONARY_LAYOUTS"] = try s.handle()
            //H: DICTIONARY(PLOTSETTINGS)(hard pointer)
            pointers["DICTIONARY_PLOTSETTINGS"] = try s.handle()
            //H: DICTIONARY(PLOTSTYLES)(hard pointer)
            pointers["DICTIONARY_PLOTSTYLES"] = try s.handle()
        }
        //R2004 +:
        if s.version >= .r2004 {
            //H: DICTIONARY (MATERIALS) (hard pointer)
            pointers["DICTIONARY_MATERIALS"] = try s.handle()
            //H: DICTIONARY (COLORS) (hard pointer)
            pointers["DICTIONARY_COLORS"] = try s.handle()
        }
        //R2007 +:
        if s.version >= .r2007 {
            //H: DICTIONARY(VISUALSTYLE)(hard pointer)
            pointers["DICTIONARY_VISUALSTYLE"] = try s.handle()
            //R2013+:
            if s.version >= .r2013 {
                //H : UNKNOWN (hard pointer)
                pointers["DICTIONARY_VISUALSTYLE"] = try s.handle()
            }
        }
        //R2000 +:
        if s.version >= .r2000 {
            //BL: Flags:
            let flags = try s.main.bitLong()
            //CELWEIGHT Flags & 0x001F
            set("$CELWEIGHT", [370], DwgLineweights.lineweight(index: Int(flags & 0x1F)).rawValue)
            //ENDCAPS Flags & 0x0060
            set("$ENDCAPS", [280], (flags & 0x60) >> 5)
            //JOINSTYLE Flags & 0x0180
            set("$JOINSTYLE", [280], (flags & 0x180) >> 7)
            //LWDISPLAY!(Flags & 0x0200)
            set("$LWDISPLAY", [290], flags & 0x200 == 0)
            //XEDIT!(Flags & 0x0400)
            set("$XEDIT", [290], flags & 0x400 == 0)
            //EXTNAMES Flags & 0x0800
            set("$EXTNAMES", [290], flags & 0x800 != 0)
            //PSTYLEMODE Flags & 0x2000
            set("$PSTYLEMODE", [290], flags & 0x2000 != 0)
            //OLESTARTUP Flags & 0x4000
            set("$OLESTARTUP", [290], flags & 0x4000 != 0)
            //BS: INSUNITS
            set("$INSUNITS", [70], try s.main.bitShort())
            //BS : CEPSNTYPE
            set("$CEPSNTYPE", [380], try s.main.bitShort())
            if header.integer("$CEPSNTYPE") == 3 {
                //H: CPSNID(present only if CEPSNTYPE == 3) (hard pointer)
                pointers["CPSNID"] = try s.handle()
            }
            //TV: FINGERPRINTGUID
            set("$FINGERPRINTGUID", [2], try s.text())
            //TV : VERSIONGUID
            set("$VERSIONGUID", [2], try s.text())
        }
        //R2004 +:
        if s.version >= .r2004 {
            //RC: SORTENTS
            set("$SORTENTS", [280], try s.main.rawByte())
            //RC : INDEXCTL
            set("$INDEXCTL", [280], try s.main.rawByte())
            //RC : HIDETEXT
            _ = try s.main.rawByte()  // HideText
            //RC : XCLIPFRAME, before R2010 the value can be 0 or 1 only.
            let frame = try s.main.rawByte()
            if s.version >= .r2010 { set("$XCLIPFRAME", [280], frame) } else { set("$XCLIPFRAME", [290], frame != 0) }
            //RC : DIMASSOC
            set("$DIMASSOC", [280], try s.main.rawByte())
            //RC : HALOGAP
            set("$HALOGAP", [280], try s.main.rawByte())
            //BS : OBSCUREDCOLOR
            _ = try s.main.bitShort()  // ObscuredColor
            //BS : INTERSECTIONCOLOR
            set("$INTERFERECOLOR", [62], try s.main.bitShort())
            //RC : OBSCUREDLTYPE
            _ = try s.main.rawByte()  // ObscuredType
            //RC: INTERSECTIONDISPLAY
            _ = try s.main.rawByte()  // IntersectionDisplay
            //TV : PROJECTNAME
            set("$PROJECTNAME", [1], try s.text())
        }
        //Common:
        //H: BLOCK_RECORD(*PAPER_SPACE)(hard pointer)
        pointers["PAPER_SPACE"] = try s.handle()
        //H: BLOCK_RECORD(*MODEL_SPACE)(hard pointer)
        pointers["MODEL_SPACE"] = try s.handle()
        //H: LTYPE(BYLAYER)(hard pointer)
        pointers["BYLAYER"] = try s.handle()
        //H: LTYPE(BYBLOCK)(hard pointer)
        pointers["BYBLOCK"] = try s.handle()
        //H: LTYPE(CONTINUOUS)(hard pointer)
        pointers["CONTINUOUS"] = try s.handle()
        //R2007 +:
        if s.version >= .r2007 {
            //B: CAMERADISPLAY
            set("$CAMERADISPLAY", [290], try s.main.bit())
            //BL : unknown
            _ = try s.main.bitLong()
            //BL : unknown
            _ = try s.main.bitLong()
            //BD : unknown
            _ = try s.main.bitDouble()
            //BD : STEPSPERSEC
            let stepsPerSecond = try s.main.bitDouble()
            do {  // ACadSharp checks stepsPerSecond >= 1 && stepsPerSecond <= 30; the value is kept as it is
                set("$STEPSPERSEC", [40], stepsPerSecond)
            }
            //BD : STEPSIZE
            set("$STEPSIZE", [40], try s.main.bitDouble())
            //BD : 3DDWFPREC
            set("$3DDWFPREC", [40], try s.main.bitDouble())
            //BD : LENSLENGTH
            set("$LENSLENGTH", [40], try s.main.bitDouble())
            //BD : CAMERAHEIGHT
            set("$CAMERAHEIGHT", [40], try s.main.bitDouble())
            //RC : SOLIDHIST
            set("$SOLIDHIST", [280], try s.main.rawByte())
            //RC : SHOWHIST
            set("$SHOWHIST", [280], try s.main.rawByte())
            //BD : PSOLWIDTH
            set("$PSOLWIDTH", [40], try s.main.bitDouble())
            //BD : PSOLHEIGHT
            set("$PSOLHEIGHT", [40], try s.main.bitDouble())
            //BD : LOFTANG1
            set("$LOFTANG1", [40], try s.main.bitDouble())
            //BD : LOFTANG2
            set("$LOFTANG2", [40], try s.main.bitDouble())
            //BD : LOFTMAG1
            set("$LOFTMAG1", [40], try s.main.bitDouble())
            //BD : LOFTMAG2
            set("$LOFTMAG2", [40], try s.main.bitDouble())
            //BS : LOFTPARAM
            set("$LOFTPARAM", [70], try s.main.bitShort())
            //RC : LOFTNORMALS
            set("$LOFTNORMALS", [280], try s.main.rawByte())
            //BD : LATITUDE
            set("$LATITUDE", [40], try s.main.bitDouble())
            //BD : LONGITUDE
            set("$LONGITUDE", [40], try s.main.bitDouble())
            //BD : NORTHDIRECTION
            set("$NORTHDIRECTION", [40], try s.main.bitDouble())
            //BL : TIMEZONE
            set("$TIMEZONE", [70], try s.main.bitLong())
            //RC : LIGHTGLYPHDISPLAY
            set("$LIGHTGLYPHDISPLAY", [280], try s.main.rawByte())
            //RC : TILEMODELIGHTSYNCH	??
            _ = try s.main.rawByte()
            //RC : DWFFRAME
            set("$DWFFRAME", [280], try s.main.rawByte())
            //RC : DGNFRAME
            set("$DGNFRAME", [280], try s.main.rawByte())
            //B : unknown
            _ = try s.main.bit()
            //CMC : INTERFERECOLOR
            set("$INTERFERECOLOR", [62], try s.cmColor())
            //H : INTERFEREOBJVS(hard pointer)
            pointers["INTERFEREOBJVS"] = try s.handle()
            //H: INTERFEREVPVS(hard pointer)
            pointers["INTERFEREVPVS"] = try s.handle()
            //H: DRAGVS(hard pointer)
            pointers["DRAGVS"] = try s.handle()
            //RC: CSHADOW
            set("$CSHADOW", [280], try s.main.rawByte())
            //BD : SHADOWPLANELOCATION
            set("$SHADOWPLANELOCATION", [40], try s.main.bitDouble())
        }
    }
}
