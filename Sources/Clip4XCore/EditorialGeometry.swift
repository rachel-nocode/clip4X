import Foundation

/// Integer pixel regions shared by FFmpeg and AppKit captions. Regions are
/// top-left coordinates; all even for H.264 4:2:0 and exact split math.
public struct EditorialGeometry: Equatable, Sendable {
    public let content: CropPlan
    public let demo: CropPlan
    public let face: CropPlan
    public let captions: CropPlan

    public init(ratio: ExportRatio, faceBand: Double = StackStyle.editorial.faceBand) {
        let size = ratio.outputSize
        let left = 80
        let right = 148
        let top = ratio == .vertical ? 128 : 64
        let bottom = ratio == .vertical ? 300 : 100
        let captionHeight = ratio == .vertical ? 148 : 116
        let gutter = 24
        let width = size.width - left - right
        let captionY = size.height - bottom - captionHeight
        let contentHeight = captionY - top - gutter
        let available = contentHeight - gutter
        let faceHeight = PixelMath.even(Int((Double(available) * min(0.82, max(0.42, faceBand))).rounded()))
        let demoHeight = available - faceHeight
        content = CropPlan(x: left, y: top, width: width, height: contentHeight)
        demo = CropPlan(x: left, y: top, width: width, height: demoHeight)
        face = CropPlan(x: left, y: top + demoHeight + gutter, width: width, height: faceHeight)
        captions = CropPlan(x: left, y: captionY, width: width, height: captionHeight)
    }

    /// Pack actual scaled regions instead of centering each independently in a
    /// fixed box. Ultra-wide demo footage stays intact without a huge gap above
    /// the speaker, and portrait sources remain centred within the safe area.
    public func packedStack(faceCrop: CropPlan, demoCrop: CropPlan) -> (demo: CropPlan, face: CropPlan) {
        func fitted(_ crop: CropPlan, _ region: CropPlan) -> (width: Int, height: Int) {
            let factor = min(
                Double(region.width) / Double(max(crop.width, 2)),
                Double(region.height) / Double(max(crop.height, 2))
            )
            return (
                max(2, PixelMath.even(Int(Double(crop.width) * factor))),
                max(2, PixelMath.even(Int(Double(crop.height) * factor)))
            )
        }
        let demoSize = fitted(demoCrop, demo)
        let faceSize = fitted(faceCrop, face)
        let gutter = face.y - (demo.y + demo.height)
        let height = demoSize.height + gutter + faceSize.height
        let top = content.y + PixelMath.even(max(0, (content.height - height) / 2))
        return (
            CropPlan(
                x: content.x + PixelMath.even((content.width - demoSize.width) / 2),
                y: top, width: demoSize.width, height: demoSize.height
            ),
            CropPlan(
                x: content.x + PixelMath.even((content.width - faceSize.width) / 2),
                y: top + demoSize.height + gutter, width: faceSize.width, height: faceSize.height
            )
        )
    }

}
