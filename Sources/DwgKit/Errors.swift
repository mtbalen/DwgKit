import Foundation

/// Why a drawing, or a part of one, couldn't be read.
public enum DwgError: Error, Equatable, Sendable {
    /// The file has no bytes.
    case empty
    /// The file is neither a DWG nor a DXF.
    case notDrawing
    /// A DWG of a version DwgKit doesn't read: R12 and before, or one it doesn't know (the six bytes it starts with).
    case unsupportedVersion(String)
    /// A drawing protected with a password.
    case encrypted
    /// A read went past the end of what holds it: the file, a section, or an object.
    case truncated
    /// A value that can't be what the format allows, with what was being read.
    case invalid(String)
}
