// Copyright 2026 Google LLC

import SwiftUI

struct ConsoleShellView: View {
  let viewport: ViewportLayout
  let controls: ConsoleControlsLayout
  let system: GameSystem
  let skin: DeltaControllerSkin
  let size: CGSize
  var showControlWells: Bool = true

  var body: some View {
    let palette = skin.palette
    let family = system.skinSystem
    Canvas { context, canvasSize in
      let full = CGRect(origin: .zero, size: canvasSize)
      let shell = Path(full)
      context.fill(
        shell,
        with: .linearGradient(
          Gradient(colors: [palette.shellTop.color, palette.shellBottom.color]),
          startPoint: .zero, endPoint: CGPoint(x: 0, y: canvasSize.height)))

      guard viewport.orientation == .portrait else { return }

      let sheen = Path(
        roundedRect: CGRect(
          x: 6, y: 4, width: canvasSize.width - 12, height: viewport.screenRegion.height * 0.55),
        cornerRadius: 28)
      context.fill(
        sheen,
        with: .linearGradient(
          Gradient(colors: [palette.shellHighlight.color.opacity(0.35), .clear]),
          startPoint: .zero, endPoint: CGPoint(x: 0, y: viewport.screenRegion.height * 0.55)))

      if skin.drawsConsoleArt {
        for side in [CGFloat(0), 1] {
          var grip = Path()
          let x = side == 0 ? 0 : canvasSize.width
          let dir: CGFloat = side == 0 ? 1 : -1
          grip.move(
            to: CGPoint(x: x, y: viewport.controlsRect.minY + viewport.controlsRect.height * 0.35))
          grip.addQuadCurve(
            to: CGPoint(x: x, y: canvasSize.height),
            control: CGPoint(
              x: x + dir * canvasSize.width * 0.16, y: viewport.controlsRect.midY + 60))
          context.stroke(grip, with: .color(palette.shellShadow.color.opacity(0.55)), lineWidth: 3)
        }
      }

      let bezelRect = viewport.bezelRect
      let bezel = Path(roundedRect: bezelRect, cornerRadius: family == .nes ? 6 : 18)
      context.fill(bezel, with: .color(palette.bezel.color))
      context.stroke(bezel, with: .color(palette.shellShadow.color.opacity(0.8)), lineWidth: 2)

      if family == .nds {
        drawDualScreenHinge(in: &context, canvasWidth: canvasSize.width, palette: palette)
      } else {
        let inner = viewport.gameRect.insetBy(dx: -3, dy: -3)
        context.fill(Path(roundedRect: inner, cornerRadius: 3), with: .color(.black))
      }

      if family == .nes {
        // Classic NES red / gold accent stripe across the top of the bezel.
        for (k, color) in [palette.accent, palette.accentSecondary].enumerated() {
          let y = bezelRect.minY + 5 + CGFloat(k) * 4
          var stripe = Path()
          stripe.move(to: CGPoint(x: bezelRect.minX + 12, y: y))
          stripe.addLine(to: CGPoint(x: bezelRect.maxX - 12, y: y))
          context.stroke(stripe, with: .color(color.color), lineWidth: 2)
        }
      }

      let labelY = viewport.gameRect.maxY + ViewportLayout.bezelPadding * 0.55 + 4
      let badgeText = "DELTA · " + skin.badge
      context.draw(
        Text(badgeText).font(
          .system(size: badgeText.count > 28 ? 8.5 : 10, weight: .heavy, design: .rounded)
        )
        .italic()
        .foregroundColor(palette.bezelText.color),
        at: CGPoint(x: bezelRect.minX + 14, y: labelY), anchor: .leading)

      if family == .genesis {
        // Sega crimson stripe running under the screen bezel.
        let y = bezelRect.maxY + 8
        context.fill(
          Path(CGRect(x: 0, y: y, width: canvasSize.width, height: 3)),
          with: .color(palette.accent.color.opacity(0.9)))
      }

      if showControlWells {
        let well = controls.dpad.insetBy(dx: -8, dy: -8)
        context.fill(Path(ellipseIn: well), with: .color(palette.shellShadow.color.opacity(0.28)))
        if let faces = faceBounds() {
          context.fill(
            Path(roundedRect: faces.insetBy(dx: -10, dy: -10), cornerRadius: faces.height),
            with: .color(palette.shellShadow.color.opacity(0.28)))
        }
      }

      let led = controls.powerLED
      context.fill(
        Path(ellipseIn: CGRect(x: led.x - 12, y: led.y - 12, width: 24, height: 24)),
        with: .radialGradient(
          Gradient(colors: [palette.led.color.opacity(0.55), .clear]), center: led,
          startRadius: 0, endRadius: 12))
      context.fill(
        Path(ellipseIn: CGRect(x: led.x - 4, y: led.y - 4, width: 8, height: 8)),
        with: .color(palette.led.color))
      context.draw(
        Text("POWER").font(.system(size: 8, weight: .bold)).foregroundColor(palette.accent.color),
        at: CGPoint(x: led.x + 26, y: led.y))
      context.draw(
        Text("Δ " + skin.consoleLogo).font(
          .system(size: skin.consoleLogo.count > 14 ? 11 : 13, weight: .black, design: .rounded)
        )
        .italic().foregroundColor(palette.accent.color),
        at: controls.badgeAnchor)

      drawSpeaker(in: &context, palette: palette)
    }
    .frame(width: size.width, height: size.height)
    .allowsHitTesting(false)
  }

  /// Nintendo DS: framed top / bottom screens with a hinge bar and hinge rings at the middle.
  private func drawDualScreenHinge(
    in context: inout GraphicsContext, canvasWidth: CGFloat, palette: GBASkinPalette
  ) {
    let game = viewport.gameRect
    let midY = game.midY
    let top = CGRect(x: game.minX, y: game.minY, width: game.width, height: game.height / 2)
    let bottom = CGRect(x: game.minX, y: midY, width: game.width, height: game.height / 2)
    for screen in [top, bottom] {
      let frame = screen.insetBy(dx: -3, dy: -3)
      context.fill(Path(roundedRect: frame, cornerRadius: 3), with: .color(.black))
      context.stroke(
        Path(roundedRect: frame.insetBy(dx: -2, dy: -2), cornerRadius: 4),
        with: .color(palette.bezelText.color.opacity(0.35)), lineWidth: 1)
    }
    let barHeight: CGFloat = 8
    let bar = CGRect(x: 0, y: midY - barHeight / 2, width: canvasWidth, height: barHeight)
    context.fill(
      Path(roundedRect: bar, cornerRadius: barHeight / 2),
      with: .linearGradient(
        Gradient(colors: [palette.shellHighlight.color, palette.shellShadow.color]),
        startPoint: CGPoint(x: 0, y: bar.minY), endPoint: CGPoint(x: 0, y: bar.maxY)))
    for x in [viewport.bezelRect.minX + 6, viewport.bezelRect.maxX - 6] {
      let ring = CGRect(x: x - 7, y: midY - 7, width: 14, height: 14)
      context.fill(Path(ellipseIn: ring), with: .color(palette.shellShadow.color))
      context.stroke(
        Path(ellipseIn: ring.insetBy(dx: 2, dy: 2)), with: .color(palette.accent.color),
        lineWidth: 1.5)
    }
  }

  private func drawSpeaker(in context: inout GraphicsContext, palette: GBASkinPalette) {
    let speaker = controls.speaker
    let ink = GraphicsContext.Shading.color(palette.shellShadow.color.opacity(0.7))
    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
      context.fill(
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: ink)
    }
    func line(_ a: CGPoint, _ b: CGPoint, width: CGFloat = 3) {
      var p = Path()
      p.move(to: a)
      p.addLine(to: b)
      context.stroke(p, with: ink, style: StrokeStyle(lineWidth: width, lineCap: .round))
    }
    switch skin.speakerStyle {
    case .agbDiagonal:
      for k in 0..<6 {
        let t = CGFloat(k) / 5
        line(
          CGPoint(x: speaker.minX + t * speaker.width * 0.6, y: speaker.maxY),
          CGPoint(x: speaker.minX + speaker.width * 0.4 + t * speaker.width * 0.6, y: speaker.minY))
      }
    case .spDots:
      for row in 0..<4 {
        for col in 0..<4 {
          dot(
            speaker.minX + (CGFloat(col) + 0.5) * speaker.width / 4,
            speaker.minY + (CGFloat(row) + 0.5) * speaker.height / 4, 2.5)
        }
      }
    case .nesHorizontal:
      for k in 0..<5 {
        let y = speaker.minY + (CGFloat(k) + 0.5) * speaker.height / 5
        line(CGPoint(x: speaker.minX, y: y), CGPoint(x: speaker.maxX, y: y), width: 2.5)
      }
    case .snesVent:
      for k in 0..<6 {
        let x = speaker.minX + (CGFloat(k) + 0.5) * speaker.width / 6
        line(CGPoint(x: x, y: speaker.minY), CGPoint(x: x, y: speaker.maxY), width: 3)
      }
    case .n64Prong:
      let c = CGPoint(x: speaker.midX, y: speaker.midY)
      let r = min(speaker.width, speaker.height) / 2
      for angle in [-90.0, 30.0, 150.0] {
        let rad = angle * Double.pi / 180
        line(c, CGPoint(x: c.x + CGFloat(cos(rad)) * r, y: c.y + CGFloat(sin(rad)) * r), width: 5)
      }
      dot(c.x, c.y, 4)
    case .gbcDots:
      for row in 0..<3 {
        let count = row == 1 ? 4 : 3
        for col in 0..<count {
          let offset = row == 1 ? 0.5 : 1.0
          dot(
            speaker.minX + (CGFloat(col) + CGFloat(offset)) * speaker.width / 4,
            speaker.minY + (CGFloat(row) + 0.5) * speaker.height / 3, 3)
        }
      }
    case .dsDualHinge:
      for row in 0..<2 {
        for col in 0..<5 {
          dot(
            speaker.minX + (CGFloat(col) + 0.5) * speaker.width / 5,
            speaker.midY + (CGFloat(row) - 0.5) * 8, 1.8)
        }
      }
    case .genesisArc:
      for k in 1...3 {
        let r = CGFloat(k) * min(speaker.width, speaker.height) / 3.2
        var arc = Path()
        arc.addArc(
          center: CGPoint(x: speaker.maxX, y: speaker.maxY), radius: r,
          startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        context.stroke(arc, with: ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
      }
    case .chip8Grille:
      for row in 0..<4 {
        for col in 0..<4 {
          let cell = speaker.width / 4
          context.fill(
            Path(
              CGRect(
                x: speaker.minX + CGFloat(col) * cell + cell * 0.2,
                y: speaker.minY + CGFloat(row) * speaker.height / 4 + cell * 0.2,
                width: cell * 0.6, height: cell * 0.6)), with: ink)
        }
      }
    }
  }

  private func faceBounds() -> CGRect? {
    let rects = Array(controls.faceButtons.values)
    guard var union = rects.first else { return nil }
    for r in rects.dropFirst() { union = union.union(r) }
    return union
  }
}

struct GBASkinPreview: View {
  let skin: GBASkin
  let selected: Bool

  var body: some View {
    DeltaSkinPreview(skin: DeltaControllerSkin(gba: skin), selected: selected)
  }
}

struct GBASkinChipRow: View {
  @Binding var selection: GBASkin

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 12) {
        ForEach(GBASkin.allCases) { skin in
          Button {
            selection = skin
          } label: {
            GBASkinPreview(skin: skin, selected: skin == selection)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(skin.displayName)
        }
      }
      .padding(.horizontal)
    }
  }
}

/// Miniature console card for a system-specific controller skin.
struct DeltaSkinPreview: View {
  let skin: DeltaControllerSkin
  let selected: Bool

  var body: some View {
    let p = skin.palette
    let fourButtons = skin.system.gamepadLayout.faceButtons.count >= 3
    VStack(spacing: 4) {
      ZStack {
        RoundedRectangle(cornerRadius: 10)
          .fill(
            LinearGradient(
              colors: [p.shellTop.color, p.shellBottom.color], startPoint: .top, endPoint: .bottom))
        if skin.system == .nds {
          VStack(spacing: 2) {
            RoundedRectangle(cornerRadius: 2).fill(p.bezel.color).frame(width: 30, height: 12)
            Capsule().fill(p.shellShadow.color).frame(width: 44, height: 2)
            RoundedRectangle(cornerRadius: 2).fill(p.bezel.color).frame(width: 30, height: 12)
          }
          .offset(y: -10)
        } else {
          RoundedRectangle(cornerRadius: 3).fill(p.bezel.color).frame(width: 34, height: 22)
            .offset(y: -8)
          if skin.system == .nes {
            Rectangle().fill(p.accent.color).frame(width: 30, height: 1.5).offset(y: -17)
          }
        }
        HStack(spacing: 14) {
          Image(systemName: "plus").font(.system(size: 10, weight: .black)).foregroundStyle(
            p.cap.color)
          if fourButtons {
            let order: [VirtualButton] = skin.system == .genesis ? [.y, .b, .a] : [.y, .x, .b, .a]
            HStack(spacing: 1.5) {
              ForEach(order, id: \.self) { button in
                Circle().fill(skin.faceColor(for: button).color).frame(width: 5.5)
              }
            }
          } else {
            HStack(spacing: 2) {
              Circle().fill(skin.faceColor(for: .b).color).frame(width: 7)
              Circle().fill(skin.faceColor(for: .a).color).frame(width: 7).offset(y: -3)
            }
          }
        }
        .offset(y: 15)
        Circle().fill(p.led.color).frame(width: 4).offset(x: 24, y: 4)
      }
      .frame(width: 64, height: 56)
      .overlay(
        RoundedRectangle(cornerRadius: 10).stroke(
          selected ? Color.deltaPurple : .clear, lineWidth: 3))
      Text(skin.displayName).font(.caption2).lineLimit(1).frame(maxWidth: 84)
    }
  }
}

/// Horizontal picker of the built-in controller skins for one system.
struct SystemSkinChipRow: View {
  let system: GameSystem
  @Binding var selection: DeltaControllerSkin

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 12) {
        ForEach(SystemSkinCatalog.skins(for: system)) { skin in
          Button {
            selection = skin
          } label: {
            DeltaSkinPreview(skin: skin, selected: skin.id == selection.id)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(skin.displayName)
        }
      }
      .padding(.horizontal)
    }
  }
}
