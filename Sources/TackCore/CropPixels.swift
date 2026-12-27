import CoreGraphics

/// A level of a verified original, in native orientation. Filtering sees only pixels inside the crop.
public enum CropPixels {
    public static func level(of original: CGImage, crop: PictureTransform.Crop, longestSide: Int) -> CGImage? {
        guard longestSide > 0, crop.x >= 0, crop.y >= 0, crop.width > 0, crop.height > 0,
              crop.width <= original.width - crop.x, crop.height <= original.height - crop.y,
              let source = original.cropping(to: CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height))
        else { return nil }
        let longest = max(crop.width, crop.height)
        guard longestSide < longest else { return source }
        func side(_ length: Int) -> Int {
            max(1, Int((Double(length) * Double(longestSide) / Double(longest)).rounded()))
        }
        let width = side(crop.width), height = side(crop.height)
        guard let context = canvasContext(data: nil, width: width, height: height) else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
