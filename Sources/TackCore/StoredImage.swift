import CoreGraphics
import Darwin
import ImageIO

/// Opens the first frame of the stored image at `path` at its full size, to be decoded where it is
/// drawn. Fails, naming the path, when the file is missing or cannot be read, is not an image, has a
/// side too long for a texture, or is a PNG or JPEG cut short, which ImageIO would decode with blank
/// rows; with io "read" when the file cannot be measured or mapped for ImageIO; and, naming both
/// sizes, when it is not `size`, the size board.json gives it, before anything is allocated for its
/// pixels. The file is checked and read through one descriptor, so the file decoded is the file checked.
public func openImage(atPath path: String, size: PixelSize) -> Result<CGImage, TackError> {
    openStoredImage(atPath: path).flatMap { _, image in
        checkSize(of: image, atPath: path, is: size).map { image }
    }
}

/// Opens the stored image at `path`, failing as `openImage(atPath:size:)` does but for its size,
/// reduced so that its longest side is at most `longestSide` pixels.
public func openImage(atPath path: String, longestSide: Int) -> Result<CGImage, TackError> {
    openStoredImage(atPath: path).flatMap { source, _ in
        reduce(source, atPath: path, longestSide: longestSide)
    }
}

/// Runs `body` on the stored image `name` names in the images folder `images` is open on, reduced so
/// that its longest side is at most `longestSide` pixels, and gives what it returns. Fails as
/// `openImage(atPath:size:)` does, its size included, with `path` the path its errors name, and with
/// io "read" when the file cannot be measured or mapped for ImageIO. The file is checked and read
/// through one descriptor, so the file decoded is the file checked.
func withStoredImage<T>(
    _ name: String, in images: Int32, path: String, size: PixelSize, longestSide: Int,
    _ body: (CGImage) throws(TackError) -> T
) throws(TackError) -> T {
    try withStoredImage(name, in: images, path: path, size: size) { source, _ throws(TackError) in
        try body(reduce(source, atPath: path, longestSide: longestSide).get())
    }
}

/// Runs `body` on the stored image `name` names in the images folder `images` is open on, as ImageIO
/// opened it, and on its first frame at full size, and gives what it returns. Fails as
/// `openImage(atPath:size:)` does, its size included, with `path` the path its errors name, and with
/// io "read" when the file cannot be measured or mapped for ImageIO. The file is checked and read
/// through one descriptor, so the file decoded is the file checked, and the frame's pixels are read
/// where `body` draws it.
func withStoredImage<T>(
    _ name: String, in images: Int32, path: String, size: PixelSize,
    _ body: (CGImageSource, CGImage) throws(TackError) -> T
) throws(TackError) -> T {
    let descriptor = try openStoredFile(name, in: images, path: path)
    defer { close(descriptor) }
    try checkStoredImage(descriptor, path: path)
    return try withImageSource(on: descriptor, path: path) { source throws(TackError) in
        let (source, image) = try firstFrame(of: source, atPath: path).get()
        try checkSize(of: image, atPath: path, is: size).get()
        return try body(source, image)
    }
}

/// Fails unless `image`, stored at `path`, is `size` pixels, the size board.json gives it.
private func checkSize(of image: CGImage, atPath path: String, is size: PixelSize) -> Result<Void, TackError> {
    guard image.width == size.width, image.height == size.height else {
        return .failure(.imageSizeChanged(
            path: path, width: image.width, height: image.height, boardWidth: size.width, boardHeight: size.height
        ))
    }
    return .success(())
}

/// The first frame of `source`, stored at `path`, reduced so that its longest side is at most
/// `longestSide`.
private func reduce(_ source: CGImageSource, atPath path: String, longestSide: Int) -> Result<CGImage, TackError> {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: longestSide,
        // As stored, like the full image: an EXIF orientation would turn it out of its panel's shape.
        kCGImageSourceCreateThumbnailWithTransform: false,
        kCGImageSourceShouldCache: false,
    ]
    guard let reduced = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
        return .failure(.notAnImage(path: path))
    }
    return .success(reduced)
}

/// The canvas behind the board, in sRGB. Images are flattened onto it, so every image texture is
/// opaque: an _srgb texture decodes each channel on its own, which darkens premultiplied partial alpha.
public let canvasColor = CGColor(srgbRed: 0.118, green: 0.118, blue: 0.118, alpha: 1)

/// Draws `image` into `pixels`, `image.width` x `image.height` pixels of 8-bit RGBA in sRGB, rows
/// packed tightly, top row first: converted from its embedded colour profile to sRGB and flattened
/// onto the canvas colour.
public func flattenOntoCanvas(_ image: CGImage, into pixels: UnsafeMutableRawBufferPointer) {
    let bytesPerRow = image.width * 4
    precondition(
        pixels.count == bytesPerRow * image.height,
        "\(pixels.count) bytes cannot hold \(image.width) x \(image.height) RGBA pixels")
    guard let context = canvasContext(data: pixels.baseAddress, width: image.width, height: image.height)
    else { preconditionFailure("Core Graphics makes 8-bit RGBA sRGB contexts") }
    drawOntoCanvas(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height), of: context)
}

/// A bitmap context for `width` x `height` pixels of 8-bit RGBA in sRGB, premultiplied, rows packed
/// tightly, top row first, drawing into `data`, or into memory of its own when `data` is nil. Nil when
/// Core Graphics makes no such context.
func canvasContext(data: UnsafeMutableRawPointer?, width: Int, height: Int) -> CGContext? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    // Core Graphics keeps the top row first in memory.
    return CGContext(
        data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
}

/// Fills `frame` of `context` with the canvas colour and draws `image` into it over that, converted from
/// its embedded colour profile to the context's colour space.
func drawOntoCanvas(_ image: CGImage, in frame: CGRect, of context: CGContext) {
    context.setFillColor(canvasColor)
    context.fill(frame)
    context.draw(image, in: frame)
}

/// Fails, naming the path, when the stored image at `path` is missing or cannot be read; is not a
/// regular file, is empty or holds only the start of a PNG or JPEG signature, none of which is an
/// image; or is a PNG or JPEG cut short. Reads only the file's first and last bytes.
func checkStoredImage(atPath path: String) throws(TackError) {
    let descriptor = try openStoredFile(path, in: AT_FDCWD, path: path)
    defer { close(descriptor) }
    try checkStoredImage(descriptor, path: path)
}

/// Opens the stored image file `name` names in the folder `directory` is open on, for reading. Fails,
/// naming `path`, when it is missing or cannot be opened.
private func openStoredFile(_ name: String, in directory: Int32, path: String) throws(TackError) -> Int32 {
    // Nonblocking, so a FIFO in the image's place does not wait for a writer.
    let descriptor = openat(directory, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else {
        let failure = errno
        throw failure == ENOENT ? .imageNotFound(path: path) : .imageUnreadable(path: path, errno: failure)
    }
    return descriptor
}

/// Fails, naming `path`, as `checkStoredImage(atPath:)` does for a file it could open, on the stored
/// image file `descriptor` is open on.
private func checkStoredImage(_ descriptor: Int32, path: String) throws(TackError) {
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { throw .io(operation: "read", path: path, errno: errno) }
    guard (info.st_mode & S_IFMT) == S_IFREG else { throw .notAnImage(path: path) }
    try checkImageEnd(descriptor, path: path)
}

/// The stored image at `path` and its first frame, not yet decoded.
private func openStoredImage(atPath path: String) -> Result<(CGImageSource, CGImage), TackError> {
    do throws(TackError) {
        let descriptor = try openStoredFile(path, in: AT_FDCWD, path: path)
        defer { close(descriptor) }
        try checkStoredImage(descriptor, path: path)
        return try withImageSource(on: descriptor, path: path) { source in firstFrame(of: source, atPath: path) }
    } catch {
        return .failure(error)
    }
}

/// `source`, the image stored at `path` as ImageIO opened it, and its first frame, not yet decoded.
private func firstFrame(of source: CGImageSource?, atPath path: String) -> Result<(CGImageSource, CGImage), TackError> {
    guard let source,
          let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    else { return .failure(.notAnImage(path: path)) }
    // `tack add` refuses these, but a stored file can be replaced by hand.
    guard image.width <= PixelSize.maxSide, image.height <= PixelSize.maxSide else {
        return .failure(.imageTooLarge(path: path, width: image.width, height: image.height))
    }
    return .success((source, image))
}
