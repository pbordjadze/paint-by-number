import Foundation

/// A template kept by an `EditTrail` as pieces it shares with the trail's other kept templates.
///
/// Two templates a few edits apart are mostly the same arrays, but an edit inserts into the
/// middle of them and shifts every span after it (`Region.indexStart`, `BoundaryEdge.pointStart`,
/// the mesh's vertex indices), so their bytes differ from the edit on. Each array is therefore
/// kept as the difference of each 32-bit word from the same word of the element before it (a
/// shift then changes one word, not every one after it), cut into pieces where the bytes say so
/// (content-defined chunking with a gear hash: the cuts follow the content, so an insertion moves
/// the pieces after it without changing them), and each piece is kept once, shared by every
/// stop that has it (`StopPieces`). At 10,000 edits of a tracing a template is 14 MB in memory and
/// a stop a line from another adds about 0.3 MB (an erasure that takes areas away, 6 MB: the
/// areas after them are numbered anew in every array that names areas, the region map's too), so
/// about 75 stops fit in `EditTrail.keptBytes`, where 12 encodings did.
///
/// Kept in memory only, within one process, so arrays are kept as their elements' bytes: a
/// template taken back is the one kept, element for element (`SharedStopsTests`).
final class SharedTemplate: Sendable {
    private let width: Int, height: Int
    private let colorSpace: RGBColorSpace
    private let pipelineVersion: UInt32
    /// nil for a template without line art.
    private let style: TemplateLineArt.Style?
    private let palette: PackedArray, regions: PackedArray, points: PackedArray, edges: PackedArray
    private let ringEdges: PackedArray, rings: PackedArray, labels: PackedArray
    private let vertices: PackedArray, vertexRegion: PackedArray, indices: PackedArray
    private let regionMap: PackedArray, detailRegions: PackedArray
    private let edgeLayers: PackedArray, edgeWeights: PackedArray, strokePoints: PackedArray
    private let strokes: PackedArray, writingStrokes: PackedArray

    init(_ t: Template, pieces: inout StopPieces) {
        width = t.width; height = t.height; colorSpace = t.colorSpace; pipelineVersion = t.pipelineVersion
        style = t.lineArt?.style
        palette = pieces.pack(t.palette)
        regions = pieces.pack(t.regions)
        points = pieces.pack(t.points)
        edges = pieces.pack(t.edges)
        // Each element's words alone, with no padding (whose bytes differ copy to copy).
        ringEdges = pieces.pack(t.ringEdges.map { $0.edge | ($0.reversed ? 1 << 31 : 0) })
        rings = pieces.pack(t.rings.map { SIMD4($0.edgeStart, $0.edgeCount, $0.isHole ? 1 : 0, 0) })
        labels = pieces.pack(t.labels)
        vertices = pieces.pack(t.mesh.vertices)
        vertexRegion = pieces.pack(t.mesh.vertexRegion)
        indices = pieces.pack(t.mesh.indices)
        regionMap = pieces.pack(t.regionMap.storage)
        detailRegions = pieces.pack(t.detailRegions)
        let lines = t.lineArt
        edgeLayers = pieces.pack(lines?.edgeLayers ?? [])
        edgeWeights = pieces.pack(lines?.edgeWeights ?? [])
        strokePoints = pieces.pack(lines?.strokePoints ?? [])
        strokes = pieces.pack((lines?.strokes ?? []).map {
            SIMD4($0.pointStart, $0.pointCount, UInt32($0.layer) | UInt32($0.weight) << 8, $0.region)
        })
        writingStrokes = pieces.pack(lines?.writingStrokes ?? [])
    }

    func template() -> Template {
        var t = Template(
            width: width, height: height, colorSpace: colorSpace,
            palette: palette.unpacked(), regions: regions.unpacked(),
            points: points.unpacked(), edges: edges.unpacked(),
            ringEdges: ringEdges.unpacked(as: UInt32.self).map { EdgeRef(edge: $0 & 0x7FFF_FFFF, reversed: $0 >> 31 != 0) },
            rings: rings.unpacked(as: SIMD4<UInt32>.self).map { Ring(edgeStart: $0.x, edgeCount: $0.y, isHole: $0.z != 0) },
            labels: labels.unpacked(),
            mesh: FillMesh(vertices: vertices.unpacked(), vertexRegion: vertexRegion.unpacked(), indices: indices.unpacked()),
            regionMap: RegionMap(width: width, height: height, storage: regionMap.unpacked()),
            pipelineVersion: pipelineVersion,
            lineArt: style.map {
                TemplateLineArt(
                    edgeLayers: edgeLayers.unpacked(), edgeWeights: edgeWeights.unpacked(), strokePoints: strokePoints.unpacked(),
                    strokes: strokes.unpacked(as: SIMD4<UInt32>.self).map {
                        InteriorStroke(pointStart: $0.x, pointCount: $0.y, layer: UInt8($0.z & 0xFF), weight: UInt8($0.z >> 8), region: $0.w)
                    },
                    style: $0, writingStrokes: writingStrokes.unpacked())
            })
        t.detailRegions = detailRegions.unpacked()
        return t
    }

    /// The bytes of its pieces, a piece it holds twice twice (what it holds sharing nothing).
    var bytes: Int {
        var bytes = 0
        forEachPiece { bytes += $0.bytes.count }
        return bytes
    }

    /// What it holds itself besides its pieces: a reference to each.
    var ownBytes: Int {
        var refs = 0
        forEachPiece { _ in refs += 1 }
        return 8 * refs + 256
    }

    /// Every piece it holds, a piece it holds twice twice.
    func forEachPiece(_ body: (StopPiece) -> Void) {
        for array in [palette, regions, points, edges, ringEdges, rings, labels, vertices, vertexRegion, indices,
                      regionMap, detailRegions, edgeLayers, edgeWeights, strokePoints, strokes, writingStrokes] {
            array.pieces.forEach(body)
        }
    }
}

/// A run of an array's bytes, as `SharedTemplate` keeps them: immutable, shared by the stops
/// that hold it.
final class StopPiece: Sendable {
    let bytes: [UInt8]
    let hash: UInt64

    init(bytes: [UInt8], hash: UInt64) {
        self.bytes = bytes; self.hash = hash
    }
}

/// An array kept as pieces: its element count and its bytes, differenced word by word
/// (`SharedTemplate`) where an element is a whole number of words.
struct PackedArray: Sendable {
    let count: Int
    let pieces: [StopPiece]

    func unpacked<T: BitwiseCopyable>(as _: T.Type = T.self) -> [T] {
        let stride = MemoryLayout<T>.stride
        return [T](unsafeUninitializedCapacity: count) { buffer, initialized in
            let raw = UnsafeMutableRawBufferPointer(buffer)
            var at = 0
            for piece in pieces {
                piece.bytes.withUnsafeBytes { raw.baseAddress!.advanced(by: at).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
                at += piece.bytes.count
            }
            precondition(at == count * stride, "a kept template's array lost its bytes")
            if stride % 4 == 0 { StopPieces.undifference(raw, words: stride / 4) }
            initialized = count
        }
    }
}

/// The pieces a trail's kept templates are made of, found by their hash so a template kept
/// after another shares every piece it has the same (a hash says where to look; the bytes are
/// compared before a piece is shared, so a collision costs a piece, never a template), and how
/// many of the kept templates hold each (`retain`, `release`): a piece no template holds goes,
/// and `held` is the bytes of those that stay, each once.
struct StopPieces: Sendable {
    private var byHash: [UInt64: [StopPiece]] = [:]
    /// How many of the templates counted hold each piece (a template holding it twice, twice).
    private var holders: [ObjectIdentifier: Int] = [:]
    /// The pieces made since the last `sweep`, which a template not yet counted may hold.
    private var fresh: [StopPiece] = []
    /// The bytes the pieces the templates counted hold come to, each piece once, with what
    /// keeping a piece costs besides its bytes (`overhead`).
    private(set) var held = 0

    /// What a piece costs besides its bytes: the object, its array and the two tables' entries.
    static let overhead = 96

    /// `template` is kept: its pieces count.
    mutating func retain(_ template: SharedTemplate) {
        held += template.ownBytes
        template.forEachPiece { piece in
            let id = ObjectIdentifier(piece)
            let n = holders[id] ?? 0
            if n == 0 { held += piece.bytes.count + Self.overhead }
            holders[id] = n + 1
        }
    }

    /// `template`, counted by `retain`, is let go: a piece no template counted holds any more goes.
    mutating func release(_ template: SharedTemplate) {
        held -= template.ownBytes
        template.forEachPiece { piece in
            let id = ObjectIdentifier(piece)
            guard let n = holders[id] else { return }
            if n > 1 {
                holders[id] = n - 1
            } else {
                holders[id] = nil
                held -= piece.bytes.count + Self.overhead
                drop(piece)
            }
        }
    }

    /// The bytes `held` would lose were `templates`, all counted, let go.
    func freed(by templates: [SharedTemplate]) -> Int {
        var taken: [ObjectIdentifier: Int] = [:]
        var bytes = 0
        for template in templates {
            bytes += template.ownBytes
            template.forEachPiece { piece in
                let id = ObjectIdentifier(piece)
                let n = (taken[id] ?? 0) + 1
                taken[id] = n
                if n == holders[id] { bytes += piece.bytes.count + Self.overhead }
            }
        }
        return bytes
    }

    /// Lets go of the pieces made since the last sweep that no template counted holds.
    mutating func sweep() {
        for piece in fresh where holders[ObjectIdentifier(piece)] == nil { drop(piece) }
        fresh = []
    }

    private mutating func drop(_ piece: StopPiece) {
        guard var same = byHash[piece.hash], let at = same.firstIndex(where: { $0 === piece }) else { return }
        same.remove(at: at)
        byHash[piece.hash] = same.isEmpty ? nil : same
    }

    mutating func pack<T: BitwiseCopyable>(_ array: [T]) -> PackedArray {
        let stride = MemoryLayout<T>.stride
        guard !array.isEmpty else { return PackedArray(count: 0, pieces: []) }
        let bytes = array.withUnsafeBytes { source in
            [UInt8](unsafeUninitializedCapacity: source.count) { buffer, made in
                let out = UnsafeMutableRawBufferPointer(buffer)
                if stride % 4 == 0 {
                    Self.difference(from: source, into: out, words: stride / 4)
                } else {
                    out.copyMemory(from: source)
                }
                made = source.count
            }
        }
        var pieces: [StopPiece] = []
        bytes.withUnsafeBytes { all in
            var start = 0
            while start < all.count {
                let end = Self.cut(all, from: start)
                pieces.append(piece(UnsafeRawBufferPointer(rebasing: all[start..<end])))
                start = end
            }
        }
        return PackedArray(count: array.count, pieces: pieces)
    }

    private mutating func piece(_ bytes: UnsafeRawBufferPointer) -> StopPiece {
        let hash = Self.hash(bytes)
        if let same = byHash[hash]?.first(where: { kept in
            kept.bytes.count == bytes.count && kept.bytes.withUnsafeBytes { memcmp($0.baseAddress!, bytes.baseAddress!, bytes.count) == 0 }
        }) {
            return same
        }
        let made = StopPiece(bytes: [UInt8](bytes), hash: hash)
        byHash[hash, default: []].append(made)
        fresh.append(made)
        return made
    }

    /// The shortest, average and longest piece: 256 bytes, about 1 KB, 8 KB. A piece costs
    /// what its scattered changes touch (an edit at 10,000 lines changes a few dozen places in
    /// the strokes), so pieces are small.
    static let shortest = 1 << 8, longest = 1 << 13
    private static let cutBits: UInt64 = 8

    /// Where the piece that starts at `start` ends: where a rolling hash of the 64 words before
    /// it (a gear hash, Xia et al., "FastCDC", 2016, taken a word at a time) has its top
    /// `cutBits` clear, at least `shortest` and at most `longest` on; where none has, as in a run
    /// of a few values the hash takes few values over, where it is least, so the cut still
    /// follows the content.
    private static func cut(_ bytes: UnsafeRawBufferPointer, from start: Int) -> Int {
        let end = min(bytes.count, start + longest)
        guard end - start > shortest else { return end }
        @inline(__always) func gear(_ i: Int) -> UInt64 {
            (UInt64(bytes.loadUnaligned(fromByteOffset: i, as: UInt32.self)) ^ 0x5354_4f50) &* 0x9E37_79B9_7F4A_7C15
        }
        var h: UInt64 = 0
        var i = start
        while i < start + shortest { h = (h << 1) &+ gear(i); i += 4 }
        var least = UInt64.max, leastAt = end
        while i + 4 <= end {
            h = (h << 1) &+ gear(i)
            i += 4
            if h >> (64 - cutBits) == 0 { return i }
            if h < least { least = h; leastAt = i }
        }
        return end == bytes.count ? end : leastAt
    }

    private static func hash(_ bytes: UnsafeRawBufferPointer) -> UInt64 {
        var h: UInt64 = 0x9E37_79B9_7F4A_7C15 ^ UInt64(bytes.count)
        var i = 0
        while i + 8 <= bytes.count {
            h = (h ^ bytes.loadUnaligned(fromByteOffset: i, as: UInt64.self)) &* 0xFF51_AFD7_ED55_8CCD
            h ^= h >> 32
            i += 8
        }
        while i < bytes.count { h = (h ^ UInt64(bytes[i])) &* 0x100_0000_01B3; i += 1 }
        return h
    }

    /// `source`'s 32-bit words, each less the same word of the element before it (`words` words
    /// an element), into `out`, as long.
    static func difference(from source: UnsafeRawBufferPointer, into out: UnsafeMutableRawBufferPointer, words: Int) {
        let count = source.count / 4
        for i in 0..<min(words, count) {
            out.storeBytes(of: source.loadUnaligned(fromByteOffset: 4 * i, as: UInt32.self), toByteOffset: 4 * i, as: UInt32.self)
        }
        var i = words
        while i < count {
            let d = source.loadUnaligned(fromByteOffset: 4 * i, as: UInt32.self)
                &- source.loadUnaligned(fromByteOffset: 4 * (i - words), as: UInt32.self)
            out.storeBytes(of: d, toByteOffset: 4 * i, as: UInt32.self)
            i += 1
        }
    }

    /// `difference(from:into:words:)` undone, in place.
    static func undifference(_ bytes: UnsafeMutableRawBufferPointer, words: Int) {
        var i = words
        while i < bytes.count / 4 {
            let v = bytes.loadUnaligned(fromByteOffset: 4 * i, as: UInt32.self)
                &+ bytes.loadUnaligned(fromByteOffset: 4 * (i - words), as: UInt32.self)
            bytes.storeBytes(of: v, toByteOffset: 4 * i, as: UInt32.self)
            i += 1
        }
    }
}

// Plain values, kept by their bytes (`PackedArray`).
extension PaletteColor: BitwiseCopyable {}
extension PixelBounds: BitwiseCopyable {}
extension Region: BitwiseCopyable {}
extension BoundaryEdge: BitwiseCopyable {}
extension Label: BitwiseCopyable {}
