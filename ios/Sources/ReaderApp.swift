import SwiftUI
import WebKit
import Network

// ═══════════════════════════════════════════════════════════
//  两种运行方式，改这一行切换：
//
//  false（默认）= 用 App 里内置的 index.html。
//                 优点：完全离线、数据最稳、不依赖网络。
//                 缺点：改了网页代码必须重新打包签名再装一次。
//
//  true          = 启动时加载你托管在 GitHub Pages 上的网页。
//                 优点：改完 push 上去，下次打开 App 就是新版，不用重装。
// ═══════════════════════════════════════════════════════════
private let useRemote = false
private let remoteURL = URL(string: "https://YOURNAME.github.io/reader/")!

@main
struct ReaderApp: App {

    init() {
        // 原生版不再创建 WebView，必须在这里显式打开数据库
        BookStore.shared.open()
    }
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ShelfView()
                    .navigationBarTitleDisplayMode(.inline)
            }
            .tint(Color(red: 0.84, green: 0.47, blue: 0.24))
            .onOpenURL { url in
                // 从「文件」App / 分享菜单用「阅读」打开
                ExternalFile.shared.pending = url
            }
        }
    }
}

/// 阅读页：原生壳 + WebView 正文
struct ReaderHost: View {

    let book: BookMeta
    let onClose: () -> Void

    var body: some View {
        ReaderWebView(bookId: book.id, onClose: onClose)
            .ignoresSafeArea()
            .background(ReaderSettings.shared.theme.background)
    }
}

// MARK: - 资源定位

enum WebAssets {

    /// 资源在 bundle 里的位置随打包方式变化（"web/" 或 "Resources/web/"），
    /// 逐个候选路径找，找不到再全盘兜底，避免装上去白屏。
    static func locate(_ fileName: String) -> URL? {
        let name = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension

        for sub in ["web", "Resources/web", "Resources"] {
            if let u = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: sub) {
                return u
            }
        }
        if let u = Bundle.main.url(forResource: name, withExtension: ext) { return u }

        if let root = Bundle.main.resourceURL,
           let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let f as URL in e where f.lastPathComponent == fileName {
                return f
            }
        }
        return nil
    }

    static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": return "text/html"
        case "js", "mjs":   return "text/javascript"
        case "css":         return "text/css"
        case "json":        return "application/json"
        case "png":         return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "svg":         return "image/svg+xml"
        case "woff2":       return "font/woff2"
        case "ttf":         return "font/ttf"
        default:            return "application/octet-stream"
        }
    }
}

// MARK: - 极简本地 HTTP 服务器
//
// 为什么不直接用自定义 scheme 或 loadFileURL：
//  · 自定义 scheme 下 WKWebView 的 IndexedDB / localStorage 受限，页面会「能开但存不住」，
//    而且 task 被取消后再回调 didFinish 会抛异常直接崩 App；
//  · file:// 的 origin 是 null，存储行为同样不可靠。
//  只有真实 http origin，网页里的 IndexedDB 才和 Safari 里一样正常工作。

final class LocalHTTPServer {

    static let shared = LocalHTTPServer()

    private var listener: NWListener?
    private(set) var port: UInt16 = 0

    /// 端口必须固定死。
    /// IndexedDB 按 origin 隔离，origin 里带端口号；如果每次启动随机分配端口，
    /// 下次打开就成了「另一个网站」，书架会全部消失。
    private let preferredPorts: [UInt16] = [41729, 41730, 41731, 41732]

    /// 启动并等待端口就绪；返回 nil 表示失败
    @discardableResult
    func start() -> UInt16? {
        if port != 0 { return port }

        for p in preferredPorts {
            if let l = makeListener(port: p), let bound = l.port?.rawValue {
                listener = l
                port = bound
                return bound
            }
        }
        // 固定端口全被占时才退到随机端口（这次等于另起一份书架，但至少能打开）
        if let l = makeListener(port: nil), let bound = l.port?.rawValue {
            listener = l
            port = bound
            return bound
        }
        return nil
    }

    private func makeListener(port preferred: UInt16?) -> NWListener? {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        // 只绑回环地址：不触发「本地网络」权限提示，外部也访问不到
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: preferred.map { NWEndpoint.Port(rawValue: $0)! } ?? .any
        )

        guard let l = try? NWListener(using: params) else { return nil }

        let sem = DispatchSemaphore(value: 0)
        var ready = false
        l.stateUpdateHandler = { state in
            switch state {
            case .ready:
                ready = true
                sem.signal()
            case .failed, .cancelled:
                sem.signal()
            default:
                break
            }
        }
        l.newConnectionHandler = { [weak self] conn in
            self?.serve(conn)
        }
        l.start(queue: .global(qos: .userInitiated))

        if sem.wait(timeout: .now() + 2) == .timedOut { l.cancel(); return nil }
        if !ready { l.cancel(); return nil }
        return l
    }

    private func serve(_ conn: NWConnection) {
        conn.start(queue: .global(qos: .userInitiated))
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { conn.cancel(); return }
            guard let data, let request = String(data: data, encoding: .utf8) else {
                conn.cancel(); return
            }

            // 只取请求行： "GET /index.html HTTP/1.1"
            let firstLine = request.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
            let parts = firstLine.split(separator: " ")
            var path = (parts.count > 1) ? String(parts[1]) : "/"
            if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
            if path.isEmpty || path == "/" { path = "/index.html" }

            let fileName = (path as NSString).lastPathComponent

            guard let fileURL = WebAssets.locate(fileName),
                  let body = try? Data(contentsOf: fileURL) else {
                self.send(conn, status: "404 Not Found", mime: "text/plain", body: Data("not found".utf8))
                return
            }

            let mime = WebAssets.mimeType(for: (fileName as NSString).pathExtension)
            self.send(conn, status: "200 OK", mime: mime, body: body)
        }
    }

    private func send(_ conn: NWConnection, status: String, mime: String, body: Data) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(mime); charset=utf-8\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-cache\r\n"
        header += "Access-Control-Allow-Origin: *\r\n"
        header += "Connection: close\r\n\r\n"

        var out = Data(header.utf8)
        out.append(body)

        conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
    }
}

// MARK: - WebView

struct ReaderWebView: UIViewRepresentable {

    let bookId: String?
    let onClose: (() -> Void)?

    init(bookId: String? = nil, onClose: (() -> Void)? = nil) {
        self.bookId = bookId
        self.onClose = onClose
    }

    func makeUIView(context: Context) -> WKWebView {
        BookStore.shared.open()

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        // 注入 SQLite 桥：网页侧用 window.__db.call(...) 读写原生数据库
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.bridgeScript,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true))
        controller.add(context.coordinator, name: "db")
        controller.add(context.coordinator, name: "ui")
        config.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.969, green: 0.961, blue: 0.941, alpha: 1)
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never

        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }

        context.coordinator.onClose = onClose
        context.coordinator.bookId = bookId
        context.coordinator.attach(webView)
        context.coordinator.loadStart()

        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// 注入到网页里的桥接代码（在页面脚本之前执行）
    static let bridgeScript = """
    (function(){
      window.__db = {
        seq: 0,
        pending: {},
        call: function(method, payload){
          return new Promise(function(resolve){
            var id = ++window.__db.seq;
            window.__db.pending[id] = resolve;
            try {
              window.webkit.messageHandlers.db.postMessage(JSON.stringify({
                id: id, method: method, payload: (payload === undefined ? null : payload)
              }));
            } catch (e) {
              delete window.__db.pending[id];
              resolve(null);
            }
          });
        },
        resolve: function(id, json){
          var fn = window.__db.pending[id];
          if(!fn) return;
          delete window.__db.pending[id];
          var v = null;
          try { v = JSON.parse(json); } catch(e) {}
          fn(v);
        }
      };
    })();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

        private weak var webView: WKWebView?
        private var triedFallback = false
        var onClose: (() -> Void)?
        var bookId: String?

        // MARK: SQLite 桥

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {

            if message.name == "ui" {
                // 网页里点了「书架」
                if let d = message.body as? [String: Any],
                   let action = d["action"] as? String,
                   action == "close" {
                    DispatchQueue.main.async { self.onClose?() }
                }
                return
            }

            guard message.name == "db" else { return }
            guard let raw = message.body as? String,
                  let data = raw.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = obj["id"] as? Int,
                  let method = obj["method"] as? String else { return }

            let payload = obj["payload"]

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = BookStore.shared.handle(method: method, payload: payload)
                let jsonData = (try? JSONSerialization.data(withJSONObject: result ?? NSNull(),
                                                           options: [.fragmentsAllowed]))
                    ?? Data("null".utf8)
                let json = String(data: jsonData, encoding: .utf8) ?? "null"

                // 用 JSON 数组包一层拿到合法的转义字符串字面量
                let literal: String
                if let d = try? JSONSerialization.data(withJSONObject: [json]),
                   let wrapped = String(data: d, encoding: .utf8) {
                    literal = String(wrapped.dropFirst().dropLast())
                } else {
                    literal = "null"
                }

                DispatchQueue.main.async {
                    self?.webView?.evaluateJavaScript("window.__db && window.__db.resolve(\(id), \(literal));")
                }
            }
        }

        func attach(_ v: WKWebView) { webView = v }

        func loadStart() {
            guard let webView else { return }

            if useRemote {
                webView.load(URLRequest(url: remoteURL))
                return
            }

            if let port = LocalHTTPServer.shared.start(),
               var comps = URLComponents(string: "http://127.0.0.1:\(port)/index.html") {
                if let bookId, !bookId.isEmpty {
                    comps.queryItems = [URLQueryItem(name: "book", value: bookId)]
                }
                if let url = comps.url {
                    webView.load(URLRequest(url: url))
                    return
                }
            }
            loadFileFallback()
        }

        /// 本地服务器起不来时的退路：直接读文件（存储可能受限，但至少能打开）
        private func loadFileFallback() {
            guard let webView else { return }
            guard let file = WebAssets.locate("index.html") else {
                showFatal("<h3>找不到内置网页</h3><p>index.html 没有被打包进 App。</p>")
                return
            }
            webView.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
        }

        private func showFatal(_ html: String) {
            let page = """
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <body style="font:16px -apple-system;padding:40px 24px;color:#333;background:#f7f5f0;line-height:1.7">
            \(html)
            </body>
            """
            webView?.loadHTMLString(page, baseURL: nil)
        }

        // MARK: 加载失败处理

        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            let ns = error as NSError
            // 用户主动取消（比如快速返回）不算错误
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }

            if useRemote && !triedFallback {
                triedFallback = true
                webView.load(URLRequest(url: remoteURL.deletingLastPathComponent()))
                return
            }
            if !triedFallback {
                triedFallback = true
                loadFileFallback()
                return
            }
            showFatal("<h3>页面加载失败</h3><p>\(ns.localizedDescription)</p><p style='color:#888;font-size:13px'>code: \(ns.code)</p>")
        }

        func webView(_ webView: WKWebView,
                     didFail navigation: WKNavigation!,
                     withError error: Error) {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        }

        // MARK: 文件选择

        @available(iOS 18.4, *)
        func webView(_ webView: WKWebView,
                     runOpenPanelWith parameters: WKOpenPanelParameters,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping ([URL]?) -> Void) {
            let picker = UIDocumentPickerViewController(
                forOpeningContentTypes: [.plainText, .text, .data],
                asCopy: true
            )
            picker.allowsMultipleSelection = parameters.allowsMultipleSelection
            PickerProxy.shared.present(picker: picker, completion: completionHandler)
        }
    }
}

// MARK: - 文档选择器桥接

final class PickerProxy: NSObject, UIDocumentPickerDelegate {

    static let shared = PickerProxy()
    private var completion: (([URL]?) -> Void)?

    func present(picker: UIDocumentPickerViewController, completion: @escaping ([URL]?) -> Void) {
        self.completion = completion
        picker.delegate = self
        topViewController()?.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        completion?(urls)
        completion = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completion?(nil)
        completion = nil
    }

    private func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var vc = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = vc?.presentedViewController { vc = presented }
        return vc ?? scene?.windows.first?.rootViewController
    }
}
