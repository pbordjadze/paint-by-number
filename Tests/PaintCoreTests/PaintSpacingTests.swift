import Foundation
import Testing
@testable import PaintCore

/// `PipelineTuning.paintSpacing`: new paintings ask for paints at least 1.5 just-noticeable
/// differences apart (the app's `CreateModel.newTuning`), so a high Colors setting stops making
/// paints a painter can't tell apart; every painting recorded without it keeps the distance,
/// and so the paints, it was made with.
@Suite("Paint spacing")
struct PaintSpacingTests {
    /// The distance as every build before `paintSpacing` derived it.
    static func before(_ colors: Int) -> Float {
        max(SegmentationParameters.jnd, 0.04 * min(1, (24 / Float(colors)).squareRoot()))
    }

    static func nearestPair(_ palette: [PaletteColor]) -> Float {
        var least = Float.infinity
        for i in palette.indices { for j in palette.indices where j > i {
            least = min(least, ColorScience.distance(palette[i].oklab, palette[j].oklab))
        } }
        return least
    }

    @Test func withoutSpacingTheDistanceIsWhatItWas() {
        for colors in GenerationSettings.colorCountRange {
            #expect(GenerationSettings(colorCount: colors).minPaletteDistance == Self.before(colors), "\(colors)")
        }
        // Below 1 never packs paints closer than one difference.
        let tight = GenerationSettings(colorCount: 150, tuning: PipelineTuning(paintSpacing: 0.5))
        #expect(tight.minPaletteDistance == SegmentationParameters.jnd)
    }

    @Test func spacingRaisesOnlyTheFloor() {
        let spaced = PipelineTuning(paintSpacing: 1.5)
        for colors in GenerationSettings.colorCountRange {
            let d = GenerationSettings(colorCount: colors, tuning: spaced).minPaletteDistance
            #expect(d == max(Self.before(colors), 1.5 * SegmentationParameters.jnd), "\(colors)")
        }
        // Small palettes are spaced wider than the floor already and don't move.
        #expect(GenerationSettings(colorCount: 24, tuning: spaced).minPaletteDistance == Self.before(24))
        #expect(GenerationSettings(colorCount: 150, tuning: spaced).minPaletteDistance == 0.03)
    }

    /// A settings record an earlier app wrote (an artwork's `meta.json`, a draft, a `.moonlight`
    /// file) has no `paintSpacing`: it reads as 1, writes back without it, and makes the very
    /// template the default tuning makes.
    @Test func settingsWithoutTheFieldDecodeAsBefore() throws {
        let json = """
        {"colorCount": 150, "detail": 0.5, "smoothness": 0.5, "seed": 24301,
         "lineArt": {"style": "classic"},
         "tuning": {"smoothing": 1, "textureFlattening": 1, "minimumCellSize": 1, "subjectEmphasis": 1,
                    "accentColors": 1, "colorfulness": 1, "subjectCellSize": 2.5, "faceCellSize": 3},
         "paintMix": "beauty"}
        """
        let recorded = try JSONDecoder().decode(GenerationSettings.self, from: Data(json.utf8))
        #expect(recorded.tuning.paintSpacing == 1)
        #expect(recorded.tuning == PipelineTuning(subjectCellSize: 2.5, faceCellSize: 3))
        #expect(recorded.minPaletteDistance == Self.before(150))
        let written = String(decoding: try JSONEncoder().encode(recorded.tuning), as: UTF8.self)
        #expect(!written.contains("paintSpacing"))
        // A tuning that sets it writes it and reads it back.
        let spaced = PipelineTuning(subjectCellSize: 2.5, faceCellSize: 3, paintSpacing: 1.5)
        let data = try JSONEncoder().encode(spaced)
        #expect(String(decoding: data, as: UTF8.self).contains("paintSpacing"))
        #expect(try JSONDecoder().decode(PipelineTuning.self, from: data) == spaced)
        // Unreadable reads as 1, as every later factor does.
        let odd = try JSONDecoder().decode(PipelineTuning.self, from: Data(#"{"paintSpacing": "wide"}"#.utf8))
        #expect(odd.paintSpacing == 1)
    }

    /// An old painting's recorded settings remake its template byte for byte, its pinned
    /// paints too (a refined painting's base, `TemplateGenerator.generate(…palette:)`).
    @Test func recordedSettingsRemakeTheOldTemplate() throws {
        let image = TestScenes.colorful()
        let old = GenerationSettings(colorCount: 150, detail: 0.3, lineArt: LineArtSettings(style: .classic), paintMix: .beauty)
        var decoded = try JSONDecoder().decode(GenerationSettings.self, from: try JSONEncoder().encode(old))
        decoded.tuning = try JSONDecoder().decode(
            PipelineTuning.self, from: Data(#"{"smoothing":1,"textureFlattening":1,"minimumCellSize":1,"subjectEmphasis":1,"accentColors":1,"colorfulness":1}"#.utf8))
        let base = try TemplateGenerator(settings: old).generate(from: image, cancel: .none).template
        let again = try TemplateGenerator(settings: decoded).generate(from: image, cancel: .none).template
        #expect(again.encoded() == base.encoded())
        let pinned = try TemplateGenerator(settings: old).generate(from: image, cancel: .none, palette: base.palette).template
        let pinnedAgain = try TemplateGenerator(settings: decoded).generate(from: image, cancel: .none, palette: base.palette).template
        #expect(pinnedAgain.encoded() == pinned.encoded())
        // Packed as before: some paints nearer than the spaced floor.
        #expect(Self.nearestPair(base.palette) < 0.03)
    }

    /// New settings at a high Colors count give paints at least 0.03 apart, with fewer paints
    /// than the packed palette but more than a middling count gives.
    @Test func newSettingsSpaceThePaints() throws {
        let image = TestScenes.colorful()
        func template(_ colors: Int, spacing: Float) throws -> Template {
            let settings = GenerationSettings(
                colorCount: colors, detail: 0.3, lineArt: LineArtSettings(style: .classic),
                tuning: PipelineTuning(paintSpacing: spacing), paintMix: .beauty)
            return try TemplateGenerator(settings: settings).generate(from: image, cancel: .none).template
        }
        let spaced = try template(150, spacing: 1.5)
        let packed = try template(150, spacing: 1)
        let middling = try template(24, spacing: 1.5)
        #expect(Self.nearestPair(spaced.palette) >= 0.03 * 0.999)
        #expect(spaced.palette.count <= packed.palette.count)
        #expect(spaced.palette.count > middling.palette.count)
        #expect(spaced.validate(minLabelRadius: LabelSizing.minimumRadius).isValid)
    }
}
