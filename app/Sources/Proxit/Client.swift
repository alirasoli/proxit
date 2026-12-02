import Foundation

final class ProxitClient {
    static let shared = ProxitClient()

    var onEvent: (([String: Any]) -> Void)?
    var onConnection: ((Bool) -> Void)?

    private let socketPath = "/var/run/com.ayport.proxit.sock"
    private let requestQueue = DispatchQueue(label: "proxit.rpc.requests")
    private let readQueue = DispatchQueue(label: "proxit.rpc.read")
    private let eventQueue = DispatchQueue(label: "proxit.rpc.events")

    private var requestFD: Int32 = -1
    private var requestBuffer = Data()
    private var requestSource: DispatchSourceRead?
    private var pending: [Int: (Any?, String?) -> Void] = [:]
    private var nextID = 1
    private let pendingLock = NSLock()
    private var requestConnected = false

    private var eventFD: Int32 = -1
    private var eventBuffer = Data()
    private var eventSource: DispatchSourceRead?

    private init() {}

    func connect() {
        requestQueue.async { [weak self] in
            self?.openRequests()
            self?.openEvents()
        }
    }

    private func openRequests() {
        if requestFD >= 0 { return }
        guard let fd = connectSocket() else {
            requestConnected = false
            notifyConnection(false)
            requestQueue.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.openRequests() }
            return
        }
        requestFD = fd
        requestConnected = true
        requestBuffer.removeAll()
        notifyConnection(true)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: readQueue)
        source.setEventHandler { [weak self] in self?.readRequests() }
        source.resume()
        requestSource = source
    }

    private func readRequests() {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let n = read(requestFD, &chunk, chunk.count)
        if n <= 0 {
            closeRequests()
            return
        }
        requestBuffer.append(chunk, count: n)
        drainRequestBuffer()
    }

    private func drainRequestBuffer() {
        while let newline = requestBuffer.firstIndex(of: 0x0A) {
            let line = requestBuffer[..<newline]
            requestBuffer.removeSubrange(...newline)
            guard !line.isEmpty,
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
            else { continue }
            let id = object["id"] as? Int ?? 0
            self.pendingLock.lock()
            let completion = self.pending.removeValue(forKey: id)
            self.pendingLock.unlock()
            completion?(object["data"], object["error"] as? String)
        }
    }

    private func closeRequests() {
        requestSource?.cancel()
        requestSource = nil
        if requestFD >= 0 { close(requestFD) }
        requestFD = -1
        if requestConnected {
            requestConnected = false
            notifyConnection(false)
        }
        self.pendingLock.lock()
        let waiting = pending
        pending.removeAll()
        self.pendingLock.unlock()
        for (_, completion) in waiting {
            completion(nil, "daemon connection lost")
        }
        requestQueue.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.openRequests() }
    }

    private func openEvents() {
        if eventFD >= 0 { return }
        guard let fd = connectSocket() else {
            eventQueue.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.openEvents() }
            return
        }
        eventFD = fd
        eventBuffer.removeAll()
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: eventQueue)
        source.setEventHandler { [weak self] in self?.readEvents() }
        source.resume()
        eventSource = source
        sendRaw(["id": 1, "method": "subscribe"], to: fd)
    }

    private func readEvents() {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let n = read(eventFD, &chunk, chunk.count)
        if n <= 0 {
            closeEvents()
            return
        }
        eventBuffer.append(chunk, count: n)
        while let newline = eventBuffer.firstIndex(of: 0x0A) {
            let line = eventBuffer[..<newline]
            eventBuffer.removeSubrange(...newline)
            guard !line.isEmpty,
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  object["event"] is String
            else { continue }
            let event = object
            DispatchQueue.main.async { [weak self] in self?.onEvent?(event) }
        }
    }

    private func closeEvents() {
        eventSource?.cancel()
        eventSource = nil
        if eventFD >= 0 { close(eventFD) }
        eventFD = -1
        eventQueue.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.openEvents() }
    }

    private func notifyConnection(_ connected: Bool) {
        DispatchQueue.main.async { [weak self] in self?.onConnection?(connected) }
    }

    func call(
        _ method: String,
        _ params: [String: Any] = [:],
        completion: @escaping (Any?, String?) -> Void
    ) {
        requestQueue.async { [weak self] in
            guard let self else { return }
            if self.requestFD < 0 {
                self.openRequests()
            }
            guard self.requestFD >= 0 else {
                DispatchQueue.main.async { completion(nil, "Proxit daemon is not running") }
                return
            }
            let id = self.nextID
            self.nextID += 1
            var request = params
            request["id"] = id
            request["method"] = method
            self.pendingLock.lock()
            self.pending[id] = { data, error in
                DispatchQueue.main.async { completion(data, error) }
            }
            self.pendingLock.unlock()
            self.sendRaw(request, to: self.requestFD)
        }
    }

    private func sendRaw(_ object: [String: Any], to fd: Int32) {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        var line = data
        line.append(0x0A)
        line.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = write(fd, base.advanced(by: offset), raw.count - offset)
                if written <= 0 { break }
                offset += written
            }
        }
    }

    private func connectSocket() -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        if fd < 0 { return nil }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let offset = MemoryLayout<sockaddr_un>.offset(of: \sockaddr_un.sun_path) ?? 2
        withUnsafeMutableBytes(of: &address) { raw in
            guard let base = raw.baseAddress else { return }
            pathBytes.withUnsafeBytes { source in
                guard let sourceBase = source.baseAddress else { return }
                let count = min(source.count, raw.count - offset)
                base.advanced(by: offset).copyMemory(from: sourceBase, byteCount: count)
            }
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketPointer in
                Darwin.connect(fd, socketPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result != 0 {
            close(fd)
            return nil
        }
        return fd
    }
}
