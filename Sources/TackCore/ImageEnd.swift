import Darwin

/// Whether the bytes of an image file go on to its format's end marker.
enum ImageEnd {
    case whole
    /// They stop before it.
    case missing
    /// They hold only the start of a PNG or JPEG signature, or nothing.
    case noImage
    /// Neither a PNG nor a JPEG.
    case unchecked
}

/// Looks for the end marker of the `size` bytes of an image file, which `read` gives by count and offset, fewer where they end:
/// a PNG must end with its IEND chunk, a JPEG with the EOI marker FF D9.
func imageEnd<Failure>(size: Int, read: (_ count: Int, _ offset: Int) throws(Failure) -> [UInt8]) throws(Failure) -> ImageEnd {
    let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    // A zero length, the type IEND and the chunk's CRC.
    let pngEnd: [UInt8] = [0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]
    let jpegStart: [UInt8] = [0xFF, 0xD8]
    let jpegEnd: [UInt8] = [0xFF, 0xD9]
    let head = try read(min(pngSignature.count, size), 0)
    let start: [UInt8]
    let end: [UInt8]
    if head.starts(with: pngSignature) {
        (start, end) = (pngSignature, pngEnd)
    } else if head.starts(with: jpegStart) {
        (start, end) = (jpegStart, jpegEnd)
    } else if head.count < pngSignature.count, pngSignature.starts(with: head) || jpegStart.starts(with: head) {
        return .noImage
    } else {
        return .unchecked
    }
    guard size >= start.count + end.count, try read(end.count, size - end.count) == end else { return .missing }
    return .whole
}

/// Refuses a PNG or JPEG file that stops before its format's end marker, as a file still being
/// written does: a PNG must end with its IEND chunk, a JPEG with the EOI marker FF D9. ImageIO
/// decodes such a file without an error and leaves the rows it lacks blank. A file that holds only
/// the start of a PNG or JPEG signature, or nothing, is not an image: ImageIO reads none from it.
/// Other formats are not checked. Errors name `path`.
public func checkImageEnd(_ descriptor: Int32, path: String) throws(TackError) {
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { throw .io(operation: "read", path: path, errno: errno) }
    let end = try imageEnd(size: Int(info.st_size)) { count, offset throws(TackError) in
        try readBytes(descriptor, count: count, at: offset, path: path)
    }
    switch end {
    case .whole, .unchecked: return
    case .missing: throw .imageTruncated(path: path)
    case .noImage: throw .notAnImage(path: path)
    }
}

/// Up to `count` bytes from `offset`; fewer when the file ends first.
private func readBytes(_ descriptor: Int32, count: Int, at offset: Int, path: String) throws(TackError) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: count)
    var done = 0
    while done < count {
        let read = bytes.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress! + done, count - done, off_t(offset + done)) }
        if read < 0 {
            if errno == EINTR { continue }
            throw .io(operation: "read", path: path, errno: errno)
        }
        if read == 0 { break }
        done += read
    }
    return Array(bytes[..<done])
}
