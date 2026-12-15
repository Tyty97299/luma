import Foundation

/// Splits a merge into tiles so the peak memory stays under a ceiling.
///
/// The maths is pure, so it can be checked without a phone:
/// `Tools/tiling_check.py` prints the same numbers for 12 MP and 48 MP.
struct TilePlanner {
    struct Tile: Equatable {
        var x: Int
        var y: Int
        var width: Int
        var height: Int
    }

    /// Bytes one RGBA16Float pixel takes.
    static let bytesPerPixel = 8

    /// The largest tile edge the planner will use.
    static let maxTileWidth = 2048
    static let maxTileHeight = 512

    /// Plan tiles for an image, given how many full-size textures a tile needs.
    ///
    /// - Parameters:
    ///   - width: image width in pixels.
    ///   - height: image height in pixels.
    ///   - frames: how many input textures one tile holds at once.
    ///   - ceiling: the most bytes the merge may use.
    static func plan(width: Int, height: Int, frames: Int, ceiling: Int) -> [Tile] {
        guard width > 0, height > 0 else { return [] }
        // Inputs, the output, and two extra tile textures for a 6-7 frame mean.
        let textures = max(1, frames) + 3
        let budgetPerTile = max(1, ceiling / textures)
        let maxPixels = max(1, budgetPerTile / bytesPerPixel)

        var tileWidth = min(width, maxTileWidth)
        var tileHeight = min(height, maxTileHeight)
        while tileWidth * tileHeight > maxPixels, tileHeight > 32 {
            tileHeight /= 2
        }
        while tileWidth * tileHeight > maxPixels, tileWidth > 32 {
            tileWidth /= 2
        }
        tileWidth = max(32, min(tileWidth, width))
        tileHeight = max(32, min(tileHeight, height))

        var tiles: [Tile] = []
        var y = 0
        while y < height {
            var x = 0
            let h = min(tileHeight, height - y)
            while x < width {
                let w = min(tileWidth, width - x)
                tiles.append(Tile(x: x, y: y, width: w, height: h))
                x += w
            }
            y += h
        }
        return tiles
    }

    /// The peak bytes a plan will hold at once.
    static func peakBytes(tiles: [Tile], frames: Int) -> Int {
        guard let largest = tiles.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return 0 }
        return largest.width * largest.height * bytesPerPixel * (max(1, frames) + 3)
    }

    /// True when the plan stays under the ceiling.
    static func fits(_ tiles: [Tile], frames: Int, ceiling: Int) -> Bool {
        peakBytes(tiles: tiles, frames: frames) <= ceiling
    }
}
