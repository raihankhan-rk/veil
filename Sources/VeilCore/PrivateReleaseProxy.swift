import Foundation
import Network

/// Lightweight loopback-only (127.0.0.1) HTTP proxy that lets Sparkle 2 fetch
/// `appcast.xml` and release archives from a **private** GitHub repository
/// using a read-only GitHub Personal Access Token stored in macOS Keychain.
/// Sparkle still performs full EdDSA signature verification on every update.
public final class PrivateReleaseProxy: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.veil.private-release-proxy")
    private var repo: String = ""
    private var token: String = ""
    public private(set) var port: UInt16 = 0

    public init() {}

    public func start(repo: String, token: String) throws -> URL {
        stop()
        self.repo = repo
        self.token = token

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let listener = try NWListener(using: params)
        self.listener = listener

        let readySemaphore = DispatchSemaphore(value: 0)
        var startError: Error?

        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.port = listener.port?.rawValue ?? 0
                readySemaphore.signal()
            case .failed(let err):
                startError = err
                readySemaphore.signal()
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection: connection)
        }

        listener.start(queue: queue)
        _ = readySemaphore.wait(timeout: .now() + 5)

        if let startError {
            throw startError
        }
        guard port > 0 else {
            throw VeilError.ioError("Failed to bind local update proxy port.")
        }

        return URL(string: "http://127.0.0.1:\(port)/appcast.xml")!
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        port = 0
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, error in
            guard let self, let data, error == nil,
                  let requestStr = String(data: data, encoding: .utf8),
                  let firstLine = requestStr.split(separator: "\r\n").first
            else {
                connection.cancel()
                return
            }

            let parts = firstLine.split(separator: " ")
            guard parts.count >= 2 else {
                connection.cancel()
                return
            }
            let path = String(parts[1])

            Task {
                await self.route(path: path, connection: connection)
            }
        }
    }

    private func route(path: String, connection: NWConnection) async {
        do {
            if path == "/appcast.xml" {
                let xml = try await fetchAndRewriteAppcast()
                sendHTTP(connection: connection, status: "200 OK", contentType: "application/xml", body: xml)
            } else if path.hasPrefix("/asset/") {
                let assetID = String(path.dropFirst("/asset/".count))
                let data = try await downloadReleaseAsset(assetID: assetID)
                sendHTTP(connection: connection, status: "200 OK", contentType: "application/octet-stream", body: data)
            } else {
                sendHTTP(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
            }
        } catch {
            let msg = Data("Proxy error: \(error.localizedDescription)".utf8)
            sendHTTP(connection: connection, status: "502 Bad Gateway", contentType: "text/plain", body: msg)
        }
    }

    private func fetchAndRewriteAppcast() async throws -> Data {
        let releaseURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
        var req = URLRequest(url: releaseURL)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Veil-Updater", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw VeilError.ioError("GitHub Releases API returned an error.")
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = json["assets"] as? [[String: Any]]
        else {
            throw VeilError.ioError("Malformed GitHub release response.")
        }

        guard let appcastAsset = assets.first(where: { ($0["name"] as? String) == "appcast.xml" }),
              let appcastID = appcastAsset["id"] as? Int
        else {
            throw VeilError.ioError("Latest release does not contain appcast.xml.")
        }

        let rawAppcast = try await downloadReleaseAsset(assetID: String(appcastID))
        guard var xmlString = String(data: rawAppcast, encoding: .utf8) else {
            return rawAppcast
        }

        // Rewrite any release asset download URLs to point through this local authenticated proxy
        for asset in assets {
            guard let name = asset["name"] as? String,
                  let assetID = asset["id"] as? Int,
                  let browserURL = asset["browser_download_url"] as? String,
                  name != "appcast.xml"
            else { continue }

            let proxiedURL = "http://127.0.0.1:\(port)/asset/\(assetID)"
            xmlString = xmlString.replacingOccurrences(of: browserURL, with: proxiedURL)
        }

        return Data(xmlString.utf8)
    }

    private func downloadReleaseAsset(assetID: String) async throws -> Data {
        let assetURL = URL(string: "https://api.github.com/repos/\(repo)/releases/assets/\(assetID)")!
        var req = URLRequest(url: assetURL)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        req.setValue("Veil-Updater", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw VeilError.ioError("Failed to download private release asset \(assetID).")
        }
        return data
    }

    private func sendHTTP(connection: NWConnection, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    deinit {
        stop()
    }
}
