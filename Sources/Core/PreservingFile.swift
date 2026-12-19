import Foundation

/// Stage a complete file before making the final name visible. Existing user files always win.
enum PreservingFile {
    static func create(at target: URL, numbered: Bool = false, write: (URL) throws -> Void) throws -> URL {
        let fm = FileManager.default
        let dir = target.deletingLastPathComponent()
        let staged = dir.appendingPathComponent(".kktools-" + UUID().uuidString)
        defer { try? fm.removeItem(at: staged) }
        try write(staged)
        for n in 1...10_000 {
            var next = target
            if n > 1 {
                let base = target.deletingPathExtension().lastPathComponent
                next = dir.appendingPathComponent("\(base) \(n)")
                if !target.pathExtension.isEmpty { next.appendPathExtension(target.pathExtension) }
            }
            do {
                // linkItem creates the destination exclusively. Fall back for volumes without hard links.
                do { try fm.linkItem(at: staged, to: next) }
                catch {
                    if fm.fileExists(atPath: next.path) { throw error }
                    try fm.copyItem(at: staged, to: next)
                }
                return next
            } catch {
                guard fm.fileExists(atPath: next.path) else { throw error }
                if !numbered { throw KKError("同名文件已存在，请更换名称") }
            }
        }
        throw KKError("找不到可用的文件名")
    }
}
