import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }

    static func adaptive(_ light: UIColor, _ dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
}

extension Color {
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: .adaptive(UIColor(hex: light), UIColor(hex: dark)))
    }

    static let brand = adaptive(0x0f5fae, 0x8bc4ff)
    static let chosen = adaptive(0xd4eaff, 0x264c6f)
    static let chrome = adaptive(0xeeeff1, 0x222a35)
    static let panel = adaptive(0xf8f8f9, 0x232a34)
    static let outline = adaptive(0xb9c0c7, 0x535e6e)
    /// The solid parts of an icon.
    static let solid = adaptive(0xde9622, 0xffd661)
}

extension View {
    /// The look of something that floats over the 3D view.
    func panel() -> some View {
        padding(.horizontal, 16).padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Every button of the workspace. Never smaller than a fingertip.
struct CommandStyle: ButtonStyle {
    var isLit = false
    var isFramed = false
    var fillsWidth = false
    @Environment(\.isEnabled) private var isEnabled

    init(isLit: Bool = false, isFramed: Bool = false, fillsWidth: Bool = false) {
        self.isLit = isLit
        self.isFramed = isFramed
        self.fillsWidth = fillsWidth
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 6)
            .frame(minWidth: 44, maxWidth: fillsWidth ? .infinity : nil, minHeight: 44)
            .foregroundStyle(configuration.role == .destructive ? Color.red : Color.brand)
            .background(isLit || configuration.isPressed ? Color.chosen : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                if isFramed {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(isLit ? Color.brand : Color.outline)
                }
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.35)
    }
}

/// A plane seen at an angle.
struct PlaneIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines([CGPoint(x: 0.08, y: 0.33), CGPoint(x: 0.62, y: 0.1), CGPoint(x: 0.92, y: 0.64),
                       CGPoint(x: 0.38, y: 0.9)])
        path.closeSubpath()
        return path.applying(.unit(to: rect))
    }
}

/// The mark of a relation, drawn on a unit square.
struct RelationIcon: Shape {
    let relation: SketchRelation

    func path(in rect: CGRect) -> Path {
        var path = Path()
        func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
            path.move(to: CGPoint(x: x1, y: y1))
            path.addLine(to: CGPoint(x: x2, y: y2))
        }
        func circle(_ x: Double, _ y: Double, _ radius: Double) {
            path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        }
        switch relation {
        case .coincident:
            line(0.1, 0.9, 0.42, 0.58)
            circle(0.5, 0.5, 0.11)
            line(0.58, 0.42, 0.9, 0.1)
        case .horizontal: line(0.1, 0.5, 0.9, 0.5)
        case .vertical: line(0.5, 0.1, 0.5, 0.9)
        case .parallel:
            line(0.15, 0.8, 0.55, 0.1)
            line(0.45, 0.9, 0.85, 0.2)
        case .perpendicular:
            line(0.5, 0.1, 0.5, 0.85)
            line(0.1, 0.85, 0.9, 0.85)
        case .equal:
            line(0.15, 0.37, 0.85, 0.37)
            line(0.15, 0.63, 0.85, 0.63)
        case .tangent:
            circle(0.5, 0.58, 0.3)
            line(0.08, 0.28, 0.92, 0.28)
        }
        return path.applying(.unit(to: rect))
    }
}

private extension CGAffineTransform {
    /// Maps the unit square onto a rectangle.
    static func unit(to rect: CGRect) -> CGAffineTransform {
        CGAffineTransform(a: rect.width, b: 0, c: 0, d: rect.height, tx: rect.minX, ty: rect.minY)
    }
}
