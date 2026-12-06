import Metal
import QuartzCore
import simd

public struct VideoColorTransform: Sendable {

    public var ycbcrMatrix: simd_float3x3

    public var ycbcrOffset: SIMD3<Float>

    public var gamutToWorking: simd_float3x3

    public var premultipliedAlpha: Bool

    public init(
        ycbcrMatrix: simd_float3x3,
        ycbcrOffset: SIMD3<Float>,
        gamutToWorking: simd_float3x3,
        premultipliedAlpha: Bool
    ) {
        self.ycbcrMatrix = ycbcrMatrix
        self.ycbcrOffset = ycbcrOffset
        self.gamutToWorking = gamutToWorking
        self.premultipliedAlpha = premultipliedAlpha
    }
}

public enum MediaSurface: @unchecked Sendable {

    case ycbcrBiplanar(luma: MTLTexture, chroma: MTLTexture, transform: VideoColorTransform, retained: [AnyObject])

    case bgra(texture: MTLTexture, transform: VideoColorTransform, retained: [AnyObject])
}

public protocol MediaTextureSource: AnyObject, Sendable {

    func surface(for mediaID: String, hostTime: CFTimeInterval) -> MediaSurface?

    func liveCadence(for mediaID: String) -> LiveCadence?

    func stillGeneration(for mediaID: String) -> UInt64?

    func playbackRemaining(for mediaID: String, hostTime: CFTimeInterval) -> Double?

    /// RLC: picks which version of a media item to draw into a box of the given
    /// aspect ratio (width / height). A media item can carry alternate files for
    /// screens of other shapes (the LED wall vs. the online feed); the source
    /// returns the key of the closest-shaped version, or `mediaID` itself.
    func variant(of mediaID: String, forAspect aspect: Double) -> String
}

extension MediaTextureSource {

    public func stillGeneration(for mediaID: String) -> UInt64? { nil }

    public func playbackRemaining(for mediaID: String, hostTime: CFTimeInterval) -> Double? { nil }

    public func variant(of mediaID: String, forAspect aspect: Double) -> String { mediaID }
}
