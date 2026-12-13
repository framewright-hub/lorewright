import Foundation
import XCTest
@testable import LorewrightCore

final class GlobeZoomTests: XCTestCase {
    let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("SampleWorld")

    func world() throws -> World {
        try World.decode(Data(contentsOf: sample.appendingPathComponent("world.json")))
    }

    func testFramesComposeWithoutMilesAndInAnyImportOrder() throws {
        var w = try world()
        let names = ["world", "continent", "country", "region", "city", "district", "street", "building"]
        w.maps = names.reversed().map { id in
            let v = MapVersion(version: 1, file: id, sha256: "", width: 2048, height: 1024, bytes: 1, note: "", added: "")
            return AtlasMap(id: id, name: id, versions: [v], canonical: 1, locked: true, place: id == "world" ? nil : id)
        }
        for (parent, child) in zip(names, names.dropFirst()) {
            try Cartography.place(child, on: parent, from: CGPoint(x: 768, y: 384), to: CGPoint(x: 1280, y: 640), in: &w)
        }
        let patches = Globe.patches(w)
        XCTAssertEqual(patches.map(\.id), Array(names.dropFirst()))
        XCTAssertEqual(patches.map(\.depth), Array(1...7))
        for p in patches {
            XCTAssertEqual(p.center.lat, 0, accuracy: 1e-8)
            XCTAssertEqual(p.center.lon, 0, accuracy: 1e-8)
            XCTAssertEqual(p.spanDegrees, 360 / pow(4.0, Double(p.depth)), accuracy: 0.00001)
        }
        try Cartography.place("country", on: "continent", from: CGPoint(x: 0, y: 0), to: CGPoint(x: 512, y: 256), in: &w)
        let city = try XCTUnwrap(Globe.patches(w).first { $0.id == "city" })
        XCTAssertEqual(city.center.lon, -33.75, accuracy: 1e-8)
        XCTAssertEqual(city.center.lat, 16.875, accuracy: 1e-8)
        let building = try XCTUnwrap(w.maps.first { $0.id == "building" })
        let projected = try XCTUnwrap(Globe.latLon(pixel: CGPoint(x: 1024, y: 512), on: building, in: w))
        XCTAssertEqual(projected, city.center)
        XCTAssertThrowsError(try Cartography.place("continent", on: "building", from: .zero, to: CGPoint(x: 20, y: 20), in: &w))
    }

    func testCursorAnchoredAcrossDateLineAndZoomSteps() throws {
        for slope in [CGPoint(x: 0.26, y: 0.12), CGPoint(x: -0.21, y: -0.18), .zero] {
            var c = LatLon(33, 179.85)
            var alt = 1.6
            let target = try XCTUnwrap(Globe.ground(center: c, altitude: alt, slope: slope))
            for next in [1.2, 0.6, 0.2, 0.02, 0.001, 0.00005, 0.02, 0.6, 1.2, 1.6] {
                c = Globe.zoomCenter(c, from: alt, to: next, slope: slope)
                let actual = try XCTUnwrap(Globe.ground(center: c, altitude: next, slope: slope))
                XCTAssertEqual(Globe.angle(actual, target), 0, accuracy: 0.0001)
                alt = next
            }
        }
        XCTAssertNil(Globe.ground(center: LatLon(0, 0), altitude: 2, slope: CGPoint(x: 1, y: 1)))
    }

    func testOffshoreAndInlandMapsCoincideWithPins() throws {
        let w = try world()
        let patches = Globe.patches(w)
        for id in ["valmyr", "saltgallows", "trucestone", "gullspire", "vessara"] {
            let p = try XCTUnwrap(patches.first { $0.place == id })
            let coords = try XCTUnwrap(w.coords(id))
            let pin = try XCTUnwrap(Globe.latLon(miles: coords, in: w))
            XCTAssertLessThan(Globe.angle(pin, p.center), 0.001, id)
            let m = try XCTUnwrap(w.maps.first { $0.id == p.id })
            let source = try XCTUnwrap(LandMask.source(m, in: w))
            XCTAssertEqual(source.outlineFromImage, ["saltgallows", "trucestone", "gullspire"].contains(id))
        }
    }

    func testCutoutKeepsBothIslandsAndWaterBetweenThem() throws {
        let c = try XCTUnwrap(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8,
                                        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        for x in [3, 80] { c.fill(CGRect(x: x, y: 40, width: 17, height: 20)) }
        let image = try XCTUnwrap(c.makeImage())
        let source = LandMaskSource(mapID: "test", name: "Isles", file: "", sha256: "", width: 100, height: 100, seeds: [])
        let mask = try XCTUnwrap(LandMask.compute(image, source))
        let texture = try XCTUnwrap(LandMask.apply(image, mask: mask))
        let bytes = try XCTUnwrap(LandMask.rgba(texture, background: false))
        func alpha(_ x: Int) -> UInt8 { bytes[4 * (5000 + x) + 3] }
        XCTAssertEqual(alpha(10), 255)
        XCTAssertEqual(alpha(50), 0)
        XCTAssertEqual(alpha(90), 255)
    }

    func testValmyrPlanIsOpaqueInsideAndFadesAtEdges() throws {
        let w = try world()
        let map = try XCTUnwrap(Cartography.map(of: "valmyr", in: w))
        let s = try XCTUnwrap(LandMask.source(map, in: w))
        let image = try XCTUnwrap(LandMask.loadImage(sample.appendingPathComponent(s.file), maxSide: 256))
        let mask = try XCTUnwrap(LandMask.compute(image, s))
        let texture = try XCTUnwrap(LandMask.apply(image, mask: mask))
        let bytes = try XCTUnwrap(LandMask.rgba(texture, background: false))
        func alpha(_ x: Int) -> UInt8 { bytes[4 * (texture.width * (texture.height / 2) + x) + 3] }
        XCTAssertEqual(alpha(texture.width / 2), 255)
        XCTAssertTrue((1...254).contains(alpha(texture.width / 5)))
        XCTAssertEqual(alpha(0), 0)
    }

    func testCreateGridWithoutChangingSample() throws {
        var w = try world()
        w.maps = []
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let grid = try Cartography.placementGrid(in: w, folder: dir)
        XCTAssertTrue(Globe.isWholePlanet(grid))
        XCTAssertEqual(grid.origin, [2048, 1024])
        XCTAssertTrue(grid.calibrated)
        w.maps = [grid]
        XCTAssertThrowsError(try Cartography.placementGrid(in: w, folder: dir))
    }
}
