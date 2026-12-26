import Foundation

public enum CompositionFilter {
    public static func baseGraph(
        ratio: ExportRatio, layout: ResolvedLayout, style: StackStyle = .talkingHead
    ) -> [String] {
        // Stack carries its chosen style itself. Fit/face receive it explicitly.
        let presentation: PresentationStyle = if case let .stack(_, _, stackStyle) = layout {
            stackStyle.presentation
        } else {
            style.presentation
        }
        if presentation == .editorial {
            return editorialGraph(ratio: ratio, layout: layout, style: style)
        }
        let size = ratio.outputSize
        switch layout {
        case .fit:
            return fitGraph(size: size, crop: nil)
        case let .face(crop):
            return fitGraph(size: size, crop: crop)
        case let .stack(face, demo, style):
            return stackGraph(size: size, face: face, demo: demo, style: style)
        }
    }

    private static func editorialGraph(
        ratio: ExportRatio, layout: ResolvedLayout, style: StackStyle
    ) -> [String] {
        let size = ratio.outputSize
        // The content is scaled to fit, not zoomed or clipped to make it fill.
        // Captions occupy a separate matte lane; reserve more space on the right
        // for Shorts/Reels/TikTok player controls.
        func panel(_ region: CropPlan, crop: CropPlan? = nil) -> String {
            let source = crop.map { "\($0.ffmpegFilter)," } ?? ""
            return source + "scale=\(region.width):\(region.height):force_original_aspect_ratio=decrease:force_divisible_by=2,setsar=1,pad=\(region.width):\(region.height):(ow-iw)/2:(oh-ih)/2:color=0x101317"
        }
        func matte(_ region: CropPlan) -> String {
            "pad=\(size.width):\(size.height):\(region.x):\(region.y):color=0x101317"
        }

        switch layout {
        case let .stack(face, demo, stackStyle):
            let geometry = EditorialGeometry(ratio: ratio, faceBand: stackStyle.faceBand)
            let packed = geometry.packedStack(faceCrop: face, demoCrop: demo)
            return [
                "[0:v]split=2[face][demo]",
                "[demo]\(panel(packed.demo, crop: demo)),\(matte(packed.demo))[base]",
                "[face]\(panel(packed.face, crop: face))[facev]",
                "[base][facev]overlay=\(packed.face.x):\(packed.face.y),setsar=1[v0]"
            ]
        case .fit, .face:
            let geometry = EditorialGeometry(ratio: ratio, faceBand: style.faceBand)
            let crop: CropPlan? = if case let .face(faceCrop) = layout { faceCrop } else { nil }
            return ["[0:v]\(panel(geometry.content, crop: crop)),\(matte(geometry.content)),setsar=1[v0]"]
        }
    }

    public static func stackMetrics(size: VideoSize, style: StackStyle) -> (
        faceHeight: Int,
        faceY: Int,
        demoMaxWidth: Int,
        demoMaxHeight: Int,
        demoY: Int
    ) {
        let minDemo = 220
        let faceHeight = PixelMath.even(
            min(Int((Double(size.height) * style.faceBand).rounded()), size.height - minDemo)
        )
        let faceY = PixelMath.even(max(0, size.height - faceHeight))
        let demoY = style.demoTopPadding
        let demoMaxWidth = PixelMath.even(max(160, size.width - style.demoSidePadding * 2))
        let demoMaxHeight = PixelMath.even(max(160, faceY + style.demoOverlap - demoY))
        return (faceHeight, faceY, demoMaxWidth, demoMaxHeight, demoY)
    }

    private static func fitGraph(size: VideoSize, crop: CropPlan?) -> [String] {
        let prefix = crop.map { "crop=\($0.width):\($0.height):\($0.x):\($0.y)," } ?? ""
        return [
            "[0:v]\(prefix)split=2[bg][fg]",
            "[bg]scale=\(size.width):\(size.height):force_original_aspect_ratio=increase,crop=\(size.width):\(size.height),gblur=sigma=32,eq=brightness=-0.06:saturation=1.12[bgv]",
            "[fg]scale=\(size.width):\(size.height):force_original_aspect_ratio=decrease[fgv]",
            "[bgv][fgv]overlay=(W-w)/2:(H-h)/2,setsar=1[v0]"
        ]
    }

    private static func stackGraph(
        size: VideoSize,
        face: CropPlan,
        demo: CropPlan,
        style: StackStyle
    ) -> [String] {
        let metrics = stackMetrics(size: size, style: style)
        let radius = style.cornerRadius
        return [
            "[0:v]split=3[bg][face][demo]",
            "[bg]scale=\(size.width):\(size.height):force_original_aspect_ratio=increase,crop=\(size.width):\(size.height),gblur=sigma=28,eq=brightness=-0.08:saturation=1.08[bgv]",
            "[face]crop=\(face.width):\(face.height):\(face.x):\(face.y),scale=\(size.width):\(metrics.faceHeight):force_original_aspect_ratio=increase,crop=\(size.width):\(metrics.faceHeight)[facev]",
            "[demo]crop=\(demo.width):\(demo.height):\(demo.x):\(demo.y),scale=\(metrics.demoMaxWidth):\(metrics.demoMaxHeight):force_original_aspect_ratio=decrease,format=rgba,\(roundedCornerFilter(radius: radius))[demov]",
            "[bgv][facev]overlay=0:\(metrics.faceY)[v1]",
            "[v1][demov]overlay=(W-w)/2:\(metrics.demoY),setsar=1[v0]"
        ]
    }

    public static func roundedCornerFilter(radius: Int) -> String {
        let r = max(8, radius)
        let alpha =
            "if(gt(abs(W/2-X),W/2-\(r))*gt(abs(H/2-Y),H/2-\(r)),if(lte(hypot(abs(W/2-X)-(W/2-\(r)),abs(H/2-Y)-(H/2-\(r))),\(r)),255,0),255)"
        return "geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='\(alpha)'"
    }
}
