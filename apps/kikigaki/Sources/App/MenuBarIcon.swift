#if os(macOS)
  import AppKit

  /// メニューバーに出す吹き出しの絵。画面のロゴ（index.html の brand）と同じ形にする。
  enum MenuBarIcon {
    /// 右下に重ねる印。
    enum Badge { case recording, paused, warning }

    static func image(_ badge: Badge?) -> NSImage {
      let image = NSImage(size: .init(width: 18, height: 18), flipped: true) { _ in
        // 印の赤を残すときは型抜きにできないので、線の色をメニューバーの明るさに合わせる
        NSColor.labelColor.set()
        bubble.stroke()
        if let badge { draw(badge) }
        return true
      }
      image.isTemplate = badge != .recording
      return image
    }

    private static var bubble: NSBezierPath {
      let path = NSBezierPath()
      path.lineWidth = 1.6
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      path.move(to: .init(x: 9, y: 3))
      path.appendArc(from: .init(x: 16, y: 3), to: .init(x: 16, y: 13), radius: 1)
      path.appendArc(from: .init(x: 16, y: 13), to: .init(x: 8, y: 13), radius: 1)
      path.line(to: .init(x: 8, y: 13))
      path.line(to: .init(x: 4, y: 16))
      path.line(to: .init(x: 4, y: 13))
      path.appendArc(from: .init(x: 2, y: 13), to: .init(x: 2, y: 3), radius: 1)
      path.appendArc(from: .init(x: 2, y: 3), to: .init(x: 9, y: 3), radius: 1)
      path.close()
      for (x, top, bottom) in [(6.0, 7.0, 9.0), (9, 5.5, 10.5), (12, 7, 9)] {
        path.move(to: .init(x: x, y: top))
        path.line(to: .init(x: x, y: bottom))
      }
      return path
    }

    private static func draw(_ badge: Badge) {
      // 吹き出しの線と混ざらないよう、印の周りをくり抜く
      NSGraphicsContext.current?.compositingOperation = .clear
      circle(radius: 5.6).fill()
      NSGraphicsContext.current?.compositingOperation = .sourceOver
      switch badge {
      case .recording:
        NSColor(srgbRed: 0.898, green: 0.216, blue: 0.173, alpha: 1).setFill()
        circle(radius: 3.8).fill()
      case .paused:
        NSBezierPath(rect: .init(x: 11, y: 10, width: 2, height: 7)).fill()
        NSBezierPath(rect: .init(x: 14.5, y: 10, width: 2, height: 7)).fill()
      case .warning:
        let triangle = NSBezierPath()
        triangle.move(to: .init(x: 13.5, y: 9.5))
        triangle.line(to: .init(x: 18, y: 17.5))
        triangle.line(to: .init(x: 9, y: 17.5))
        triangle.close()
        triangle.fill()
      }
    }

    private static func circle(radius: CGFloat) -> NSBezierPath {
      let center = NSRect(x: 13.5, y: 13.5, width: 0, height: 0)
      return .init(ovalIn: center.insetBy(dx: -radius, dy: -radius))
    }
  }
#endif
