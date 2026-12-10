import SwiftUI
import WebKit

// ═══════════════════════════════════════════════════════════
//  两种运行方式，改这一行切换：
//
//  false（默认）= 用 App 里内置的 index.html。
//                 优点：完全离线、数据最稳、不依赖网络。
//                 缺点：改了网页代码必须重新打包签名再装一次。
//
//  true          = 启动时加载你托管在 GitHub Pages 上的网页。
//                 优点：改完 push 上去，下次打开 App 就是新版，不用重装。
//                 缺点：需要联网；Safari/WebView 的本地数据挂在那个域名下。
//                 用的话把下面 remoteURL 换成你的地址。
// ═══════════════════════════════════════════════════════════
private let useRemote = false
private let remoteURL = URL(string: "https://YOURNAME.github.io/reader/")!
private let localURL  = URL(string: "app://local/index.html")!

@main
struct ReaderApp: App {
    var body: some Scene {
        WindowGroup {
            ReaderWebView()
                .ignoresSafeArea()
                .preferredColorScheme(nil)
        }
    }
}

/// 用 WKURLSchemeHandler 提供 app://local/... 的静态资源。
/// 比 loadFileURL 好在：有一个稳定的 origin，IndexedDB / localStorage 才能可靠持久化。
struct ReaderWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()

        // 让网页用起来像原生 App：允许内联媒体、允许 JS
        config.setURLSchemeHandler(WebAssetHandler(), forURLScheme: "app")
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never

        // 想用「工作台 → 浏览器 → 检查器」调样式时打开
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }

        webView.load(URLRequest(url: useRemote ? remoteURL : localURL))
        context.coordinator.webView = webView
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        weak var webView: WKWebView?

        /// 远程模式没网时自动退回内置版本，不至于打开是白屏
        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            guard useRemote, webView.url?.scheme != "app" else { return }
            webView.load(URLRequest(url: localURL))
        }

        /// 网页里的 <input type="file"> 走系统文件选择器。
        /// 注意：这个 delegate 方法是 iOS 18.4 才引入的；
        /// 更早的系统上 WKWebView 会自己弹文档选择器，不需要我们处理。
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

/// 把 UIDocumentPicker 的 result 回传给最近一次打开的 panel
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
        return vc
    }
}

/// app://local/xxx  →  App Bundle 里 Resources/web/xxx
final class WebAssetHandler: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(NSError(domain: "Reader", code: 400))
            return
        }

        var path = url.path
        if path.isEmpty || path == "/" { path = "/index.html" }
        let file = (path as NSString).lastPathComponent

        guard let fileURL = Self.locate(file) else {
            task.didFailWithError(NSError(domain: "Reader", code: 404))
            return
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let ext = (file as NSString).pathExtension
            let response = URLResponse(url: url,
                                       mimeType: Self.mimeType(for: ext),
                                       expectedContentLength: data.count,
                                       textEncodingName: "utf-8")
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        } catch {
            task.didFailWithError(error)
        }
    }

    /// 资源在 bundle 里的位置随打包方式变化（"web/" 或 "Resources/web/"），
    /// 逐个候选路径找，找不到再全盘兜底，避免装上去白屏。
    private static func locate(_ file: String) -> URL? {
        let name = (file as NSString).deletingPathExtension
        let ext = (file as NSString).pathExtension
        for sub in ["web", "Resources/web", "Resources"] {
            if let u = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: sub) {
                return u
            }
        }
        if let u = Bundle.main.url(forResource: name, withExtension: ext) { return u }
        if let root = Bundle.main.resourceURL,
           let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let f as URL in e where f.lastPathComponent == file {
                return f
            }
        }
        return nil
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        // 单文件资源，无需中断
    }

    private static func mimeType(for ext: String) -> String {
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
