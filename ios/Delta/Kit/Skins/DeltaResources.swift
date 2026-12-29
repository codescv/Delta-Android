// Copyright 2026 Google LLC

import CoreGraphics
import Foundation
import UIKit

private final class DeltaResourcesBundleToken {}

/// Access to bundled Delta resources (official controller skins and UI assets).
///
/// Resources are flattened into the app (or test) bundle root, so controller skin files are
/// prefixed with the skin system id (e.g. `gba_info.json`, `gba_iphone_edgetoedge_portrait.pdf`).
public enum DeltaResources {
  /// The bundle containing DeltaKit resources (the app bundle, or the xctest bundle in tests).
  public static let bundle = Bundle(for: DeltaResourcesBundleToken.self)

  private static let resourceSubdirectories = ["ControllerSkins", "DeltaAssets", "OpenVGDB"]

  public static func url(_ name: String, _ ext: String) -> URL? {
    if let found = bundle.url(forResource: name, withExtension: ext)
      ?? Bundle.main.url(forResource: name, withExtension: ext)
    {
      return found
    }
    for sub in resourceSubdirectories {
      if let found = bundle.url(forResource: name, withExtension: ext, subdirectory: sub)
        ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: sub)
      {
        return found
      }
    }
    return nil
  }

  private static var defaultDisplayScale: CGFloat {
    let traitScale = UITraitCollection.current.displayScale
    if traitScale > 0 { return traitScale }
    if Thread.isMainThread {
      let sceneScale = MainActor.assumeIsolated {
        UIApplication.shared.connectedScenes
          .compactMap { $0 as? UIWindowScene }
          .map(\.screen.scale)
          .max()
      }
      if let sceneScale, sceneScale > 0 { return sceneScale }
    }
    return 3
  }

  /// Loads a PNG asset that ships with @2x / @3x variants (e.g. `PauseSaveState`).
  public static func image(named name: String) -> UIImage? {
    if let img = UIImage(named: name, in: bundle, with: nil) ?? UIImage(named: name) {
      return img
    }
    // Folder-reference fallback for standalone Xcode bundles (DeltaAssets/).
    let scale = Int(defaultDisplayScale.rounded())
    let suffixes = scale >= 3 ? ["@3x", "@2x", ""] : ["@2x", "@3x", ""]
    for suffix in suffixes {
      if let imgURL = url("\(name)\(suffix)", "png"),
        let img = UIImage(contentsOfFile: imgURL.path)
      {
        let imgScale: CGFloat = suffix == "@3x" ? 3 : (suffix == "@2x" ? 2 : 1)
        if let cg = img.cgImage {
          return UIImage(cgImage: cg, scale: imgScale, orientation: img.imageOrientation)
        }
        return img
      }
    }
    return nil
  }

  private static let pdfCache = NSCache<NSString, UIImage>()

  /// Renders the first page of a bundled PDF (file name without the extension).
  ///
  /// - Parameters:
  ///   - size: Target size in points; defaults to the PDF's media box size.
  ///   - scale: Pixel scale (defaults to the main screen scale for crisp Retina rendering).
  public static func pdfImage(named name: String, size: CGSize? = nil, scale: CGFloat = 0)
    -> UIImage?
  {
    guard let url = url(name, "pdf") else { return nil }
    return pdfImage(at: url, size: size, scale: scale)
  }

  public static func pdfImage(at url: URL, size: CGSize? = nil, scale: CGFloat = 0) -> UIImage? {
    let resolvedScale = scale > 0 ? scale : defaultDisplayScale
    let key =
      "\(url.path)|\(size.map { "\($0.width)x\($0.height)" } ?? "native")|\(resolvedScale)"
      as NSString
    if let cached = pdfCache.object(forKey: key) { return cached }
    guard let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1) else {
      return nil
    }
    let box = page.getBoxRect(.mediaBox)
    let target = size ?? box.size
    guard target.width > 0, target.height > 0, box.width > 0, box.height > 0 else { return nil }
    let format = UIGraphicsImageRendererFormat()
    format.scale = resolvedScale
    format.opaque = false
    let image = UIGraphicsImageRenderer(size: target, format: format).image { ctx in
      let cg = ctx.cgContext
      // PDF coordinates are bottom-left based.
      cg.translateBy(x: 0, y: target.height)
      cg.scaleBy(x: target.width / box.width, y: -target.height / box.height)
      cg.translateBy(x: -box.minX, y: -box.minY)
      cg.interpolationQuality = .high
      cg.drawPDFPage(page)
    }
    pdfCache.setObject(image, forKey: key)
    return image
  }

  /// Official Delta controller icon for a system's library page (template image).
  public static func controllerIcon(for system: GameSystem, height: CGFloat = 20) -> UIImage? {
    let name: String
    switch system.category {
    case .gba: name = "GBA"
    case .gb, .gbc: name = "GBC"
    case .nes: name = "NES"
    case .snes: name = "SNES"
    case .n64: name = "N64"
    case .nds: name = "DS"
    case .genesis, .masterSystem, .gameGear: name = "Genesis"
    default: return nil
    }
    guard let url = url("ControllerIcon_\(name)", "pdf"),
      let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1)
    else { return nil }
    let box = page.getBoxRect(.mediaBox)
    guard box.height > 0 else { return nil }
    let size = CGSize(width: box.width * height / box.height, height: height)
    return pdfImage(at: url, size: size)?.withRenderingMode(.alwaysTemplate)
  }
}
