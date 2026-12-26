//
//  AirDropShelfEngine.swift
//  TarganBar
//
//  File shelf with bounded QLThumbnailGenerator cache, native AirDrop sharing,
//  drag-out support, and optional on-demand LAN HTTP QR file transfer (Network.framework).
//

import AppKit
import CoreImage
import Foundation
import Network
import QuickLookThumbnailing

struct TarganShelfItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let name: String
    let sizeText: String
    let isDirectory: Bool

    static func == (lhs: TarganShelfItem, rhs: TarganShelfItem) -> Bool {
        lhs.id == rhs.id && lhs.url == rhs.url
    }
}

@MainActor
final class AirDropShelfEngine: ObservableObject {
    static let shared = AirDropShelfEngine()

    @Published private(set) var items: [TarganShelfItem] = []
    @Published private(set) var thumbnails: [UUID: NSImage] = [:]
    @Published private(set) var isLanServerRunning: Bool = false
    @Published private(set) var lanShareURLString: String?
    @Published private(set) var lanQRCodeImage: NSImage?
    @Published var statusToast: String?

    private let maxThumbnailCache = 24
    private var lanListener: NWListener?
    private let lanQueue = DispatchQueue(label: "com.targanbar.lanshare", qos: .utility)

    private init() {}

    func addFiles(_ urls: [URL]) {
        var added = 0
        for raw in urls {
            let url = raw.standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            guard !items.contains(where: { $0.url == url }) else { continue }

            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .localizedNameKey])
            let isDir = values?.isDirectory ?? false
            let sizeBytes = Int64(values?.fileSize ?? 0)
            let sizeStr = isDir ? "文件夹" : ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
            let name = values?.localizedName ?? url.lastPathComponent

            let item = TarganShelfItem(
                id: UUID(),
                url: url,
                name: name,
                sizeText: sizeStr,
                isDirectory: isDir
            )
            items.insert(item, at: 0)
            generateThumbnail(for: item)
            added += 1
        }
        if added > 0 {
            showToast("已暂存 \(added) 个项目")
        }
    }

    func remove(_ item: TarganShelfItem) {
        items.removeAll { $0.id == item.id }
        thumbnails.removeValue(forKey: item.id)
        if items.isEmpty && isLanServerRunning {
            stopLanServer()
        }
    }

    func clearAll() {
        items.removeAll()
        thumbnails.removeAll()
        if isLanServerRunning {
            stopLanServer()
        }
    }

    func sendViaAirDrop(_ targetItems: [TarganShelfItem]? = nil) {
        let urls = (targetItems ?? items).map(\.url)
        guard !urls.isEmpty else {
            showToast("暂存架为空，请先拖入文件")
            return
        }
        if let service = NSSharingService(named: .sendViaAirDrop) {
            service.perform(withItems: urls)
            showToast("已唤起 AirDrop 隔空投送")
        } else {
            showToast("当前系统暂不可用 AirDrop")
        }
    }

    func copyPaths() {
        guard !items.isEmpty else { return }
        let joined = items.map { $0.url.path }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(joined, forType: .string)
        showToast("已复制 \(items.count) 条路径")
    }

    // MARK: - Bounded QuickLook Thumbnail Generation

    private func generateThumbnail(for item: TarganShelfItem) {
        if thumbnails.count >= maxThumbnailCache {
            let validIDs = Set(items.prefix(maxThumbnailCache).map(\.id))
            thumbnails = thumbnails.filter { validIDs.contains($0.key) }
        }
        let fallback = NSWorkspace.shared.icon(forFile: item.url.path)
        fallback.size = NSSize(width: 36, height: 36)
        thumbnails[item.id] = fallback

        guard !item.isDirectory else { return }
        let req = QLThumbnailGenerator.Request(
            fileAt: item.url,
            size: CGSize(width: 72, height: 72),
            scale: NSScreen.main?.backingScaleFactor ?? 2.0,
            representationTypes: .thumbnail
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
            guard let cg = rep?.cgImage else { return }
            let img = NSImage(cgImage: cg, size: NSSize(width: 36, height: 36))
            Task { @MainActor [weak self] in
                guard let self, self.items.contains(where: { $0.id == item.id }) else { return }
                self.thumbnails[item.id] = img
            }
        }
    }

    // MARK: - On-Demand Zero-Idle-Cost LAN HTTP QR Transfer

    func toggleLanServer() {
        if isLanServerRunning {
            stopLanServer()
        } else {
            startLanServer()
        }
    }

    func startLanServer() {
        guard !isLanServerRunning else { return }
        guard !items.isEmpty else {
            showToast("请先拖入文件再开启局域网快传")
            return
        }
        guard let ip = Self.localWiFiIPv4() else {
            showToast("未检测到局域网 IP 地址")
            return
        }

        do {
            let listener = try NWListener(using: .tcp, on: .any)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        if let port = listener.port?.rawValue {
                            let url = "http://\(ip):\(port)/"
                            self.lanShareURLString = url
                            self.lanQRCodeImage = Self.makeQRCode(from: url)
                            self.isLanServerRunning = true
                            self.showToast("局域网快传已开启")
                        }
                    case .failed, .cancelled:
                        self.isLanServerRunning = false
                        self.lanShareURLString = nil
                        self.lanQRCodeImage = nil
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleLanConnection(conn)
            }
            lanListener = listener
            listener.start(queue: lanQueue)
        } catch {
            showToast("局域网服务启动失败")
        }
    }

    func stopLanServer() {
        lanListener?.cancel()
        lanListener = nil
        isLanServerRunning = false
        lanShareURLString = nil
        lanQRCodeImage = nil
    }

    private nonisolated func handleLanConnection(_ conn: NWConnection) {
        conn.start(queue: lanQueue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self, let data, let reqText = String(data: data, encoding: .utf8) else {
                conn.cancel()
                return
            }
            let firstLine = reqText.split(separator: "\r\n").first.map(String.init) ?? ""
            let parts = firstLine.split(separator: " ")
            let rawPath = parts.count >= 2 ? String(parts[1]) : "/"

            Task { @MainActor in
                let snapshot = self.items
                self.lanQueue.async {
                    Self.respondHTTP(path: rawPath, items: snapshot, on: conn)
                }
            }
        }
    }

    nonisolated static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private nonisolated static func respondHTTP(path: String, items: [TarganShelfItem], on conn: NWConnection) {
        if path.hasPrefix("/file/") {
            let idStr = String(path.dropFirst("/file/".count))
            if let match = items.first(where: { $0.id.uuidString == idStr && !$0.isDirectory }) {
                let size = (try? match.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if size > 100 * 1024 * 1024 {
                    let body = Data("File exceeds 100 MB limit".utf8)
                    let header = "HTTP/1.1 413 Payload Too Large\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                    conn.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
                    return
                }
                if let fileData = try? Data(contentsOf: match.url) {
                    let encoded = match.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "download"
                    let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment; filename*=UTF-8''\(encoded)\r\nContent-Length: \(fileData.count)\r\nConnection: close\r\n\r\n"
                    var payload = Data(header.utf8)
                    payload.append(fileData)
                    conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
                    return
                }
            }
            let body = Data("File not found".utf8)
            let header = "HTTP/1.1 404 Not Found\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            conn.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
            return
        }

        let rows = items.filter { !$0.isDirectory }.map { item in
            let safeName = escapeHTML(item.name)
            return "<a class='row' href='/file/\(item.id.uuidString)'><span>\(safeName)</span><small>\(escapeHTML(item.sizeText))</small></a>"
        }.joined()

        let html = """
        <!DOCTYPE html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>
        <title>TarganBar 局域网快传</title>
        <style>body{font-family:-apple-system,sans-serif;background:#0a0d14;color:#f3f6fc;margin:0;padding:24px;}
        h2{margin:0 0 16px;font-size:18px;} .row{display:flex;justify-content:space-between;align-items:center;
        padding:14px 16px;margin-bottom:10px;background:#141b29;border:1px solid #243047;border-radius:12px;
        color:#fff;text-decoration:none;font-size:14px;} small{color:#8da2c0;}</style></head>
        <body><h2>TarganBar 局域网快传</h2>\(rows.isEmpty ? "<p>暂无可下载文件（文件夹请先压缩）</p>" : rows)</body></html>
        """
        let body = Data(html.utf8)
        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
    }

    private static func makeQRCode(from string: String) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator"),
              let data = string.data(using: .utf8) else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let ciImg = filter.outputImage else { return nil }
        let scaled = ciImg.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        let rep = NSCIImageRep(ciImage: scaled)
        let nsImg = NSImage(size: rep.size)
        nsImg.addRepresentation(rep)
        return nsImg
    }

    private static func localWiFiIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            if (flags & (IFF_UP | IFF_RUNNING | IFF_LOOPBACK)) == (IFF_UP | IFF_RUNNING),
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostname)
                    let name = String(cString: current.pointee.ifa_name)
                    if name == "en0" { return ip }
                    if name.hasPrefix("en") && fallback == nil { fallback = ip }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return fallback
    }

    private func showToast(_ text: String) {
        statusToast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            if self?.statusToast == text {
                self?.statusToast = nil
            }
        }
    }
}
