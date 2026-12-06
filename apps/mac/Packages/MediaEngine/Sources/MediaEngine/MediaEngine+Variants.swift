import AVFoundation
import CoreGraphics
import RenderEngine

// RLC: screen-shaped media variants.
//
// A media item (say a sermon background made at 2880x1152 for the LED wall)
// can name alternate files made for screens of another shape (the same art at
// 1920x1080 for the online feed). When the primary item plays, its variants
// play alongside it, silently, under their own engine keys. Transport commands
// sent to the primary (pause, resume, seek, stop) are applied to its variants
// too, so the operator only ever controls one item.
//
// At draw time the compositor asks `variant(of:forAspect:)` with the shape of
// the box it is about to fill, and gets back whichever version is closest in
// shape. A screen with no matching variant keeps drawing the primary.

/// Which variant keys follow which primary key.
struct VariantLinks: Sendable {
    /// primary engine key -> variant engine keys, in the order they were added
    var byPrimary: [String: [String]] = [:]

    var allVariantKeys: Set<String> {
        Set(byPrimary.values.flatMap { $0 })
    }
}

extension MediaEngine {

    /// The engine key a variant plays under. Namespaced so a file used both
    /// directly and as a variant never collides with itself.
    public static func variantKey(primary: String, variantMediaID: String) -> String {
        "variant::\(primary)::\(variantMediaID)"
    }

    func variantKeys(of primary: String) -> [String] {
        variantLinks.value.byPrimary[primary] ?? []
    }

    private func link(variantKey key: String, to primary: String) {
        variantLinks.withLock { links in
            var keys = links.byPrimary[primary] ?? []
            if !keys.contains(key) { keys.append(key) }
            links.byPrimary[primary] = keys
        }
    }

    func stopVariants(of primary: String) {
        let keys = variantLinks.withLock { links -> [String] in
            let keys = links.byPrimary[primary] ?? []
            links.byPrimary[primary] = nil
            return keys
        }
        for key in keys {
            replacePlayer(nil, for: key)
            stills.withLock { $0[key] = nil }
        }
    }

    /// Plays `media` as a silent, shape-matched stand-in for `primary`.
    /// Call after the primary has started; the variant picks up the primary's
    /// position and play/pause state so both stay together.
    public func playVariant(
        _ media: PreparedMedia, variantMediaID: String, of primary: String, loop: Bool,
        options: PlaybackOptions = PlaybackOptions()
    ) {
        let key = Self.variantKey(primary: primary, variantMediaID: variantMediaID)
        let player = MediaPlayer(
            media: media, loop: loop, factory: factory, audioDeviceUID: audioDeviceUID.value,
            audioSink: nil, audioDelay: videoAudioDelay, options: options
        )
        player.setAudioVolume(0)
        link(variantKey: key, to: primary)
        replacePlayer(player, for: key)
        stills.withLock { $0[key] = nil }

        player.play()
        if let lead = players.value[primary]?.transport {
            if lead.position > 0.05 {
                player.seek(to: lead.position, precise: true)
            }
            if !lead.isPlaying {
                player.pause()
            }
        }
    }

    /// Shows a still image as a shape-matched stand-in for `primary`.
    public func showVariantStill(url: URL, variantMediaID: String, of primary: String) async throws {
        let key = Self.variantKey(primary: primary, variantMediaID: variantMediaID)
        link(variantKey: key, to: primary)
        try await showStill(url: url, id: key)
    }

    /// Natural pixel size of whatever is loaded under `key`, if anything.
    func loadedSize(for key: String) -> CGSize? {
        if let player = players.value[key] {
            let size = player.media.naturalSize
            return CGSize(width: abs(size.width), height: abs(size.height))
        }
        return stills.value[key]?.size
    }

    /// Of the primary and its loaded variants, the key whose shape is closest
    /// to `aspect` (compared on a log scale, so 2:1 vs 1:1 counts the same as
    /// 1:1 vs 1:2). The primary wins ties and anything that isn't loaded yet.
    public func variant(of mediaID: String, forAspect aspect: Double) -> String {
        let keys = variantKeys(of: mediaID)
        guard !keys.isEmpty, aspect.isFinite, aspect > 0 else { return mediaID }

        func distance(_ key: String) -> Double? {
            guard let size = loadedSize(for: key), size.width > 0, size.height > 0 else { return nil }
            return abs(log(Double(size.width / size.height)) - log(aspect))
        }

        var best = mediaID
        var bestDistance = distance(mediaID) ?? .infinity
        for key in keys {
            guard players.value[key] != nil || stills.value[key] != nil,
                  let candidate = distance(key)
            else { continue }
            if candidate < bestDistance - 0.01 {
                best = key
                bestDistance = candidate
            }
        }
        return best
    }
}
