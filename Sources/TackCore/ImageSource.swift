import Darwin
import Foundation
import ImageIO

/// Runs `body` on the image file `descriptor` is open on as ImageIO opens it with `options`, or on
/// nil when the file is empty or ImageIO opens no image source on it. ImageIO is given a read-only
/// mapping of the file and reads the bytes it needs from it, not the whole file at once. Fails with
/// io "read", naming `path`, when the file cannot be measured or mapped.
func withImageSource<T>(
    on descriptor: Int32, path: String, options: CFDictionary? = nil,
    _ body: (CGImageSource?) throws(TackError) -> T
) throws(TackError) -> T {
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { throw .io(operation: "read", path: path, errno: errno) }
    guard info.st_size > 0 else { return try body(nil) }
    guard let mapping = mmap(nil, Int(info.st_size), PROT_READ, MAP_PRIVATE, descriptor, 0), mapping != MAP_FAILED else {
        throw .io(operation: "read", path: path, errno: errno)
    }
    let bytes = Data(bytesNoCopy: mapping, count: Int(info.st_size), deallocator: .unmap)
    return try body(CGImageSourceCreateWithData(bytes as CFData, options))
}
