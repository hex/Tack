import Darwin

/// Refuses, as unsupported-volume naming `board`, a board whose folder, or the folder it is to be made
/// in, `folder` is open on, when that folder is on a volume Tack cannot keep a board on, as
/// `unsupportedFormat(ofFileSystemType:)` tells it from the file system type fstatfs gives. Fails
/// with io naming `board` when fstatfs fails.
func checkSupportedVolume(_ folder: Int32, board: String) throws(TackError) {
    var info = statfs()
    guard fstatfs(folder, &info) == 0 else { throw .io(operation: "stat", path: board, errno: errno) }
    // f_fstypename holds the type's name, ended by a NUL within its fixed size.
    let type = withUnsafeBytes(of: info.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    if let format = unsupportedFormat(ofFileSystemType: type) { throw .unsupportedVolume(path: board, format: format) }
}

/// The name of the format of a volume of file system type `type`, as fstatfs names it, when Tack
/// cannot keep a board there: FAT32 for msdos, which also names FAT12 and FAT16 volumes, and ExFAT
/// for exfat. As macOS mounts them, neither takes a rename that must replace nothing, and a file's
/// inode there changes once bytes are written to it, so a board's writes cannot be checked by
/// identity. Gives nil for any other type, an unknown one included.
func unsupportedFormat(ofFileSystemType type: String) -> String? {
    switch type {
    case "msdos": "FAT32"
    case "exfat": "ExFAT"
    default: nil
    }
}
