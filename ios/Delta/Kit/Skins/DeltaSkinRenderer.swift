// Copyright 2026 Google LLC

import CoreGraphics
import Foundation
import UIKit

/// Renders official Delta controller skins (ported from DeltaCore's `UIImage+PDF` and
/// `ControllerSkin` image loading): the background artwork plus per-item assets, at Retina scale.
public enum DeltaSkinRenderer {
  /// Loads a skin asset (PDF rendered at `size`, or PNG) for `skin`.
  public static func image(named name: String, skin: DeltaSkin, size: CGSize, scale: CGFloat = 0)
    -> UIImage?
  {
    guard size.width > 0, size.height > 0, let url = skin.assetURL(name) else { return nil }
    if url.pathExtension.lowercased() == "pdf" {
      return DeltaResources.pdfImage(at: url, size: size, scale: scale)
    }
    return UIImage(contentsOfFile: url.path)
  }

  /// Renders a full preview of a laid-out skin: black background, placeholder game screens and
  /// the controller artwork with item assets (used for skin thumbnails and snapshot tests).
  public static func preview(
    of layout: DeltaSkinLayout, size: CGSize, scale: CGFloat = 2,
    screenColor: UIColor = UIColor(white: 0.22, alpha: 1)
  ) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    format.opaque = true
    return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
      UIColor.black.setFill()
      ctx.fill(CGRect(origin: .zero, size: size))
      screenColor.setFill()
      for screen in layout.screens {
        ctx.fill(screen.frame)
      }
      let alpha: CGFloat = layout.representation.translucent ? 0.7 : 1
      if let name = layout.representation.backgroundAsset,
        let background = image(
          named: name, skin: layout.skin, size: layout.controllerFrame.size, scale: scale)
      {
        background.draw(in: layout.controllerFrame, blendMode: .normal, alpha: alpha)
      }
      for placed in layout.items {
        guard let name = placed.item.assetName else { continue }
        var rect = placed.frame
        if placed.item.kind == .thumbstick, let assetSize = placed.item.assetSize {
          let w = assetSize.width * layout.controllerFrame.width
          let h = assetSize.height * layout.controllerFrame.height
          rect = CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
        }
        image(named: name, skin: layout.skin, size: rect.size, scale: scale)?
          .draw(in: rect, blendMode: .normal, alpha: alpha)
      }
    }
  }
}
