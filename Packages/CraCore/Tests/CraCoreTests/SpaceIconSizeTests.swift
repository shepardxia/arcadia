import CoreGraphics
import CraCore
import Foundation
import Testing

/// Optical size normalization across emojis, SF symbols and custom space pictures (Settings ▸ Design ▸ Pages ▸
/// "Normalize space icon sizes").
struct SpaceIconSizeTests {
    @Test func opticalSpaceIconSizeNormalization() throws {
        // 10×10 canvas with a 4×4 solid opaque square in the middle (transparent margin all around).
        var solid = [UInt8](repeating: 0, count: 10 * 10 * 4)
        for y in 3..<7 {
            for x in 3..<7 {
                let i = (y * 10 + x) * 4
                solid[i] = 255; solid[i + 1] = 255; solid[i + 2] = 255; solid[i + 3] = 255
            }
        }
        let solidMetrics = try #require(SpaceIconSize.contentMetrics(rgba: solid, width: 10, height: 10))
        #expect(solidMetrics.bounds == CGRect(x: 3, y: 3, width: 4, height: 4))
        #expect(solidMetrics.fillRatio > 0.99)

        // 10×10 canvas with a thin vertical 1×8 stroke (sparse glyph).
        var sparse = [UInt8](repeating: 0, count: 10 * 10 * 4)
        for y in 1..<9 {
            let i = (y * 10 + 5) * 4
            sparse[i] = 255; sparse[i + 1] = 255; sparse[i + 2] = 255; sparse[i + 3] = 255
        }
        let sparseMetrics = try #require(SpaceIconSize.contentMetrics(rgba: sparse, width: 10, height: 10))
        #expect(sparseMetrics.bounds == CGRect(x: 5, y: 1, width: 1, height: 8))
        #expect(sparseMetrics.fillRatio < 0.20)

        // Transparent image yields nil.
        #expect(SpaceIconSize.contentMetrics(rgba: [UInt8](repeating: 0, count: 4 * 4 * 4), width: 4, height: 4) == nil)

        // Sparse stays full scale (1.0), solid square is optically dampened (~0.76).
        let sparseScale = SpaceIconSize.opticalScale(fillRatio: sparseMetrics.fillRatio)
        let solidScale = SpaceIconSize.opticalScale(fillRatio: solidMetrics.fillRatio)
        #expect(sparseScale == 1.0)
        #expect(solidScale < 0.80 && solidScale > 0.70)

        // Fitted rect centres the solid square smaller than the sparse stroke's height.
        let solidRect = SpaceIconSize.fittedRect(contentSize: solidMetrics.bounds.size, inCanvas: 100, fillRatio: solidMetrics.fillRatio)
        let sparseRect = SpaceIconSize.fittedRect(contentSize: sparseMetrics.bounds.size, inCanvas: 100, fillRatio: sparseMetrics.fillRatio)
        #expect(solidRect.width < sparseRect.height)
        #expect(abs(solidRect.midX - 50) < 0.01 && abs(solidRect.midY - 50) < 0.01)

        // Emoji font sizing makes a solid square emoji smaller than a sparse emoji at the same target box.
        let solidEmoji = SpaceIconSize.emojiFontSize(target: 14, sampleFontSize: 32,
                                                     metrics: SpaceIconSize.ContentMetrics(bounds: CGRect(x: 16, y: 16, width: 32, height: 32), fillRatio: 0.95))
        let sparseEmoji = SpaceIconSize.emojiFontSize(target: 14, sampleFontSize: 32,
                                                      metrics: SpaceIconSize.ContentMetrics(bounds: CGRect(x: 16, y: 16, width: 32, height: 32), fillRatio: 0.25))
        #expect(solidEmoji < sparseEmoji)
        #expect(SpaceIconSize.dockTarget(cellWidth: SpaceDock.cellWidth) == 14)
    }

    @Test func settingDefaultsOffRoundTripsAndIsReportedAndIndexed() throws {
        var settings = AppSettings()
        #expect(!settings.normalizeSpaceIconSize)
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!older.normalizeSpaceIconSize)
        settings.normalizeSpaceIconSize = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.normalizeSpaceIconSize)

        #expect(UsageStats.reportedSettings.contains("normalizeSpaceIconSize"))
        #expect(SettingsIndex.entries.contains { $0.title == "Normalize space icon sizes" && $0.page == .pages })
    }
}
