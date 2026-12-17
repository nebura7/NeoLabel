//
//  MediaSize.swift
//  NeoLabel
//
//  Understands the two PageSize naming styles of the supported label printers.
//

import CoreGraphics
import Foundation

/// Brother names are millimetres ("29x90mm"). Dymo names are PostScript
/// points, 72 pt = 1 inch ("w79h252", with an optional variant suffix
/// like "w167h288.1"). Other names ("30334_2-1_4_in_x_1-1_4_in") are unknown.
nonisolated enum MediaSize {
    static let pointsPerMillimetre = 72.0 / 25.4

    /// Page size in points, or nil if the name has an unknown format.
    static func points(for name: String) -> CGSize? {
        if let size = millimetreSize(name) {
            return CGSize(width: size.width * pointsPerMillimetre, height: size.height * pointsPerMillimetre)
        }
        return pointSize(name)
    }

    /// Text for the UI, e.g. "30252 Address · 28 × 89 mm".
    /// `label` is the readable name from the PPD, if there is one. Without it,
    /// Dymo point names keep the raw name, because several Dymo sizes are equal
    /// in mm ("w154h198", "w154h198.1") and must stay distinguishable.
    static func displayName(for name: String, label: String? = nil) -> String {
        let millimetres = millimetreText(for: name)
        if let label {
            guard let millimetres, !label.localizedCaseInsensitiveContains("mm") else { return label }
            return "\(label) · \(millimetres)"
        }
        guard let millimetres else { return name }
        return pointSize(name) != nil ? "\(millimetres) (\(name))" : millimetres
    }

    /// "w79h252" -> "28 × 89 mm", "29x90mm" -> "29 × 90 mm", other names -> nil.
    static func millimetreText(for name: String) -> String? {
        let size: CGSize
        if let points = pointSize(name) {
            size = CGSize(width: points.width / pointsPerMillimetre, height: points.height / pointsPerMillimetre)
        } else if let millimetres = millimetreSize(name) {
            size = millimetres
        } else {
            return nil
        }
        return "\(Int(size.width.rounded())) × \(Int(size.height.rounded())) mm"
    }

    /// "29x90mm" -> (29, 90) in millimetres.
    static func millimetreSize(_ name: String) -> CGSize? {
        guard name.hasSuffix("mm") else { return nil }
        let parts = name.dropLast(2).split(separator: "x")
        guard parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]) else { return nil }
        return CGSize(width: width, height: height)
    }

    /// "w79h252" or "w167h288.1" -> (79, 252) in points.
    static func pointSize(_ name: String) -> CGSize? {
        guard name.hasPrefix("w"), let hIndex = name.firstIndex(of: "h") else { return nil }
        let widthText = name[name.index(after: name.startIndex)..<hIndex]
        let heightText = name[name.index(after: hIndex)...].split(separator: ".").first ?? ""
        guard let width = Double(widthText), let height = Double(heightText) else { return nil }
        return CGSize(width: width, height: height)
    }
}
