import Foundation

/// 진단 기록. 켜 두면 ~/Library/Logs/Autolang/diag.log에 이벤트 종류와 판정 수치만 남김.
/// 입력한 글자, 키 코드, 단어 내용은 기록하지 않음. 파일은 이 Mac 밖으로 보내지 않음.
final class Diag {
    static let shared = Diag()
    static let defaultsKey = "diagnostics"

    let url: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Autolang/diag.log")
    private let queue = DispatchQueue(label: "autolang.diag")
    private var handle: FileHandle?
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    private(set) var enabled = UserDefaults.standard.bool(forKey: Diag.defaultsKey)

    func setEnabled(_ on: Bool) {
        if !on { log("diagnostics off") }
        enabled = on
        UserDefaults.standard.set(on, forKey: Diag.defaultsKey)
        if on { log("diagnostics on") }
        if !on { queue.async { try? self.handle?.close(); self.handle = nil } }
    }

    /// 이벤트 탭 안에서도 부르므로 파일 쓰기는 별도 큐에서 함
    func log(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        let line = "\(formatter.string(from: Date())) \(message())\n"
        queue.async { self.write(line) }
    }

    private func write(_ line: String) {
        if handle == nil {
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            handle = try? FileHandle(forWritingTo: url)
            _ = try? handle?.seekToEnd()
        }
        try? handle?.write(contentsOf: Data(line.utf8))
    }
}
