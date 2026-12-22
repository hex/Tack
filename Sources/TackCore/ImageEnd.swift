import Darwin

/// Refuses a PNG or JPEG file that stops before its format's end marker, as a file still being
/// written does: a PNG must end with its IEND chunk, a JPEG with the EOI marker FF D9. ImageIO
/// decodes such a file without an error and leaves the rows it lacks blank. A file that holds only
/// the start of a PNG or JPEG signature, or nothing, is not an image: ImageIO reads none from it.
/// Other formats are not checked. Errors name `path`.
public func checkImageEnd(_ descriptor: Int32, path: String) throws(TackError) {
    let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    // A zero length, the type IEND and the chunk's CRC.
    let pngEnd: [UInt8] = [0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]
    let jpegStart: [UInt8] = [0xFF, 0xD8]
    let jpegEnd: [UInt8] = [0xFF, 0xD9]
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { throw .io(operation: "read", path: path, errno: errno) }
    let size = Int(info.st_size)
    let head = try readBytes(descriptor, count: min(pngSignature.count, size), at: 0, path: path)
    let start: [UInt8]
    let end: [UInt8]
    if head.starts(with: pngSignature) {
        (start, end) = (pngSignature, pngEnd)
    } else if head.starts(with: jpegStart) {
        (start, end) = (jpegStart, jpegEnd)
    } else if head.count < pngSignature.count, pngSignature.starts(with: head) || jpegStart.starts(with: head) {
        throw .notAnImage(path: path)
    } else {
        return
    }
    guard size >= start.count + end.count,
          try readBytes(descriptor, count: end.count, at: size - end.count, path: path) == end
    else { throw .imageTruncated(path: path) }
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
