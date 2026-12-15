import XCTest
@testable import LumaMath

/// The tile planner must cover every pixel exactly once and stay under the
/// ceiling for every size and frame count the app can ask for.
final class TilePlannerTests: XCTestCase {
    private let ceiling = 512 * 1024 * 1024
    private let sizes: [(width: Int, height: Int)] = [
        (1000, 750),
        (4000, 3000),
        (4032, 3024),
        (8064, 6048),
        (12000, 9000)
    ]

    func testCoverageIsExactAndTilesStayInBounds() {
        for size in sizes {
            for frames in 1...7 {
                let tiles = TilePlanner.plan(width: size.width, height: size.height,
                                             frames: frames, ceiling: ceiling)
                XCTAssertFalse(tiles.isEmpty)
                var area = 0
                for tile in tiles {
                    XCTAssertGreaterThan(tile.width, 0)
                    XCTAssertGreaterThan(tile.height, 0)
                    XCTAssertGreaterThanOrEqual(tile.x, 0)
                    XCTAssertGreaterThanOrEqual(tile.y, 0)
                    XCTAssertLessThanOrEqual(tile.x + tile.width, size.width)
                    XCTAssertLessThanOrEqual(tile.y + tile.height, size.height)
                    area += tile.width * tile.height
                }
                XCTAssertEqual(area, size.width * size.height,
                               "Tiles must cover \(size.width)x\(size.height) exactly")
            }
        }
    }

    func testPeakStaysUnderTheCeiling() {
        for size in sizes {
            for frames in 1...7 {
                let tiles = TilePlanner.plan(width: size.width, height: size.height,
                                             frames: frames, ceiling: ceiling)
                let peak = TilePlanner.peakBytes(tiles: tiles, frames: frames)
                XCTAssertLessThanOrEqual(peak, ceiling, "\(size.width)x\(size.height) x \(frames) frames")
                XCTAssertTrue(TilePlanner.fits(tiles, frames: frames, ceiling: ceiling))
            }
        }
    }

    func testPeakCountsTheExtraTextures() {
        let tiles = TilePlanner.plan(width: 4000, height: 3000, frames: 7, ceiling: ceiling)
        guard let largest = tiles.max(by: { $0.width * $0.height < $1.width * $1.height }) else {
            return XCTFail("A plan must exist")
        }
        // Inputs, the output, and the two extra tile textures of a 7-frame mean.
        let expected = largest.width * largest.height * TilePlanner.bytesPerPixel * (7 + 3)
        XCTAssertEqual(TilePlanner.peakBytes(tiles: tiles, frames: 7), expected)
    }

    func testATinyCeilingStillProducesAValidPlan() {
        let tiles = TilePlanner.plan(width: 8064, height: 6048, frames: 7, ceiling: 1_000_000)
        XCTAssertFalse(tiles.isEmpty)
        var area = 0
        for tile in tiles {
            XCTAssertLessThanOrEqual(tile.width, TilePlanner.maxTileWidth)
            XCTAssertLessThanOrEqual(tile.height, TilePlanner.maxTileHeight)
            area += tile.width * tile.height
        }
        XCTAssertEqual(area, 8064 * 6048)
    }

    func testLargeFramesAreSplitIntoMoreTiles() {
        let small = TilePlanner.plan(width: 1000, height: 750, frames: 7, ceiling: ceiling)
        let huge = TilePlanner.plan(width: 12000, height: 9000, frames: 7, ceiling: ceiling)
        XCTAssertGreaterThan(huge.count, small.count)
        XCTAssertGreaterThan(huge.count, 1)
        for tile in huge {
            XCTAssertLessThanOrEqual(tile.width, TilePlanner.maxTileWidth)
            XCTAssertLessThanOrEqual(tile.height, TilePlanner.maxTileHeight)
        }
    }
}
