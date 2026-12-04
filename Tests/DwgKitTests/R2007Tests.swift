import Foundation
import Testing
@testable import DwgKit

struct R2007Tests {
    @Test func literalOrdersArePermutations() {
        for n in 1...32 {
            #expect(DwgR2007Decompressor.orders[n].sorted() == Array(0..<n), "\(n)")
        }
    }

    @Test func deinterleaving() {
        // Two blocks of 3, interleaved: a0 b0 a1 b1 a2 b2.
        let out = DwgR2007Layout.deinterleave([1, 4, 2, 5, 3, 6], factor: 2, block: 3, count: 6)
        #expect(out == [1, 2, 3, 4, 5, 6])
    }

    @Test func randomBytesNeverCrash() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            let count = Int.random(in: 1...300, using: &generator)
            let bytes = (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
            _ = try? DwgR2007Decompressor.decompress(bytes, start: 0, length: count, size: Int.random(in: 0...2000))
            _ = try? DwgR2007Layout(bytes + [UInt8](repeating: 0, count: 0x500))
        }
    }

    @Test func damagedPageSizesThrowRatherThanAbort() throws {
        let url = try #require(Fixtures.versions(of: "basic").first { $0.version == .r2007 }?.dwg)
        let bytes = [UInt8](try Data(contentsOf: url))
        let layout = try DwgR2007Layout(bytes)
        let name = try #require(layout.sections.first { $0.value.encoding == 4 && !$0.value.pages.isEmpty }?.key
                                ?? layout.sections.first { !$0.value.pages.isEmpty }?.key)
        // A compressed size far past its page (once an allocation of terabytes in de-interleaving), one that
        // overflows when rounded up, and a page placed past what a section can be.
        for damage: (inout DwgR2007Layout.SectionPage) -> Void in [
            { $0.compressedSize = 1 << 40 }, { $0.compressedSize = Int.max }, { $0.offset = 1 << 31 },
        ] {
            var damaged = layout
            damage(&damaged.sections[name]!.pages[0])
            #expect(throws: DwgError.self) { try damaged.section(name, in: bytes) }
        }
    }

    @Test func theFixtureIsPaged() throws {
        let url = try #require(Fixtures.versions(of: "basic").first { $0.version == .r2007 }?.dwg)
        let bytes = [UInt8](try Data(contentsOf: url))
        let layout = try DwgR2007Layout(bytes)
        for name in ["AcDb:Header", "AcDb:Classes", "AcDb:Handles", "AcDb:AcDbObjects"] {
            #expect((try layout.section(name, in: bytes))?.isEmpty == false, "\(name)")
        }
    }
}
