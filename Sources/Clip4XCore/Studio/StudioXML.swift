import Foundation

/// Editable original-media cuts and source markers. Framing and burned captions
/// live in the approved MP4. The XML deliberately does not simulate those effects.
public enum StudioXML {
    public static func document(_ project: StudioProject, indices: [Int]) throws -> String {
        try project.validate()
        guard !indices.isEmpty, Set(indices).count == indices.count else {
            throw Clip4XError.invalidMedia("Choose at least one distinct timeline.")
        }
        let source = project.source
        let rate = source.frameRate.split(separator: "/").compactMap { Int32($0) }
        let duration = rate.count == 2 && rate[0] > 0 && rate[1] > 0
            ? " frameDuration=\"\(rate[1])/\(rate[0])s\"" : ""
        let media = attribute(source.url.absoluteString)
        let filename = attribute(source.url.lastPathComponent)
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10">
          <resources>
            <format id="r1" width="\(source.width)" height="\(source.height)"\(duration)/>
            <asset id="r2" name="\(filename)" start="0s" duration="\(time(source.length))" hasVideo="1" hasAudio="\(source.hasAudio ? 1 : 0)" format="r1">
              <media-rep kind="original-media" src="\(media)"/>
            </asset>
            <format id="r3" width="1080" height="1920" frameDuration="1/30s"/>
            <format id="r4" width="1920" height="1080" frameDuration="1/30s"/>
          </resources>
          <event name="\(attribute(project.title))">

        """
        for i in indices {
            let edit = try project.cut(i).edit
            let format = edit.settings.canvas == .vertical ? "r3" : "r4"
            xml += """
                <project name="\(attribute(edit.name))">
                  <sequence format="\(format)" duration="\(time(edit.timeline.count))" tcStart="0s" tcFormat="NDF">
                    <spine>

            """
            var offset = 0
            for clip in edit.timeline.clips {
                let r = clip.range
                xml += "          <asset-clip ref=\"r2\" name=\"\(attribute(clip.label))\" format=\"r1\" offset=\"\(time(offset))\" start=\"\(time(r.start))\" duration=\"\(time(r.count))\">\n"
                for note in project.notes where r.contains(note.sourceFrame) {
                    xml += "            <marker start=\"\(time(note.sourceFrame))\" duration=\"1/30s\" value=\"\(attribute(note.text))\"/>\n"
                }
                xml += "          </asset-clip>\n"
                offset += r.count
            }
            xml += "        </spine>\n      </sequence>\n    </project>\n"
        }
        return xml + "  </event>\n</fcpxml>\n"
    }

    private static func time(_ frame: Int) -> String { frame == 0 ? "0s" : "\(frame)/30s" }

    private static func attribute(_ s: String) -> String {
        let printable = s.unicodeScalars.filter { $0.value >= 32 && $0.value != 0xfffe && $0.value != 0xffff }
        return String(String.UnicodeScalarView(printable))
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
