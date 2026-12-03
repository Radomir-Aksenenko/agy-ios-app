import Foundation
import ObjectiveC
import SwiftUI
import UIKit
import WebKit

private final class CleanWKWebView: WKWebView {
    override var inputAccessoryView: UIView? { nil }

    func hideKeyboardAccessoryBar() {
        guard let contentView = scrollView.subviews.first(where: {
            String(describing: type(of: $0)).hasPrefix("WKContent")
        }) else { return }

        let currentName = String(describing: type(of: contentView))
        if currentName.hasSuffix("_NoInputAccessory") { return }

        let noInputClassName = "\(currentName)_NoInputAccessory"
        var targetClass: AnyClass? = NSClassFromString(noInputClassName)
        if targetClass == nil {
            guard let superClass = object_getClass(contentView),
                  let newClass = objc_allocateClassPair(superClass, noInputClassName, 0) else {
                return
            }
            let nilBlock: @convention(block) (AnyObject) -> UIView? = { _ in nil }
            let imp = imp_implementationWithBlock(nilBlock)
            let sel = #selector(getter: UIResponder.inputAccessoryView)
            if let method = class_getInstanceMethod(UIResponder.self, sel),
               let types = method_getTypeEncoding(method) {
                class_addMethod(newClass, sel, imp, types)
            }
            objc_registerClassPair(newClass)
            targetClass = newClass
        }
        if let targetClass {
            object_setClass(contentView, targetClass)
        }
    }
}

extension Notification.Name {
    static let agyDeviceDidShake = Notification.Name("agyDeviceDidShake")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            NotificationCenter.default.post(name: .agyDeviceDidShake, object: nil)
        }
        super.motionEnded(motion, with: event)
    }
}

struct ExtractedWebMedia: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let mimeType: String
    let data: Data

    var isImage: Bool {
        mimeType.lowercased().hasPrefix("image/")
    }
}

final class RemoteWebController: ObservableObject {
    @Published var currentURL: String = ""
    @Published var pageTitle: String = "Antigravity"
    @Published var isLoading: Bool = false
    @Published var estimatedProgress: Double = 0
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var downloadStatus: String?
    @Published var downloadedFileURL: URL?
    @Published var extractedMedia: [ExtractedWebMedia] = []
    @Published var isExtractingMedia: Bool = false
    @Published var showMediaGallery: Bool = false

    weak var webView: WKWebView?

    func load(_ urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: normalized) else { return }
        webView?.load(URLRequest(url: url))
    }

    func reload() {
        webView?.reload()
    }

    func goBack() {
        webView?.goBack()
    }

    func goForward() {
        webView?.goForward()
    }

    func setSuspendedForBackground(_ suspended: Bool) {
        webView?.setAllMediaPlaybackSuspended(suspended, completionHandler: nil)
        let js = suspended
            ? "window.__agyBgPaused = true;"
            : "window.__agyBgPaused = false;"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    func applyVisualPreferences(performanceMode: Bool, compactMobile: Bool, zoomPercent: Int) {
        let clampedZoom = max(75, min(125, zoomPercent))
        webView?.pageZoom = CGFloat(clampedZoom) / 100.0
        let js = Self.buildVisualPreferencesJS(
            performanceMode: performanceMode,
            compactMobile: compactMobile
        )
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    func extractChatMedia() {
        guard let webView else { return }
        isExtractingMedia = true
        extractedMedia = []

        let js = """
        (async () => {
          const results = [];
          const seen = new Set();
          const imgs = Array.from(document.querySelectorAll('img'));
          for (const img of imgs) {
            try {
              const rect = img.getBoundingClientRect();
              if (rect.width < 48 || rect.height < 48) continue;
              const src = img.currentSrc || img.src || '';
              if (!src || seen.has(src)) continue;
              seen.add(src);
              let dataURL = '';
              if (src.startsWith('data:image/')) {
                dataURL = src;
              } else {
                const resp = await fetch(src, { credentials: 'include' });
                const blob = await resp.blob();
                if (!blob.type.startsWith('image/') || blob.size < 1024) continue;
                dataURL = await new Promise((resolve, reject) => {
                  const reader = new FileReader();
                  reader.onloadend = () => resolve(reader.result || '');
                  reader.onerror = reject;
                  reader.readAsDataURL(blob);
                });
              }
              if (dataURL && dataURL.includes(',')) {
                const alt = (img.alt || '').trim().replace(/[^a-zA-Z0-9._-]/g, '_');
                const ext = (dataURL.match(/^data:image\\/([a-zA-Z0-9+.-]+)/) || [])[1] || 'png';
                const cleanExt = ext.replace('jpeg', 'jpg').replace('svg+xml', 'svg');
                results.push({
                  name: (alt ? alt.slice(0, 40) : 'media_' + (results.length + 1)) + '.' + cleanExt,
                  dataURL: dataURL
                });
              }
              if (results.length >= 30) break;
            } catch (e) {}
          }
          window.webkit.messageHandlers.agyMedia.postMessage({ type: 'mediaList', items: results });
        })();
        """
        webView.evaluateJavaScript(js) { [weak self] _, err in
            if err != nil {
                Task { @MainActor in
                    self?.isExtractingMedia = false
                }
            }
        }
    }

    static func clearWebData() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        await store.removeData(ofTypes: types, for: records)
    }

    // Injected at documentStart: tells Google's React SPA to use reduced motion and caps rAF to 30fps (huge battery win on 120Hz ProMotion)
    static func buildBatteryStartScript(performanceMode: Bool) -> String {
        guard performanceMode else { return "" }
        return """
        (() => {
          if (window.__agyBatteryPatched) return;
          window.__agyBatteryPatched = true;

          // Force prefers-reduced-motion: reduce so React disables JS/CSS animations natively
          const origMatchMedia = window.matchMedia ? window.matchMedia.bind(window) : null;
          if (origMatchMedia) {
            window.matchMedia = function(query) {
              if (typeof query === 'string' && query.includes('prefers-reduced-motion')) {
                const isReduce = query.includes('reduce');
                return {
                  matches: isReduce,
                  media: query,
                  onchange: null,
                  addListener: function() {},
                  removeListener: function() {},
                  addEventListener: function() {},
                  removeEventListener: function() {},
                  dispatchEvent: function() { return false; }
                };
              }
              return origMatchMedia(query);
            };
          }

          // Cap requestAnimationFrame to ~30fps (33ms) and pause completely when backgrounded
          const origRAF = window.requestAnimationFrame ? window.requestAnimationFrame.bind(window) : null;
          const origCancelRAF = window.cancelAnimationFrame ? window.cancelAnimationFrame.bind(window) : null;
          if (origRAF && origCancelRAF) {
            let nextId = 1;
            const timers = new Map();
            let lastRun = 0;
            window.requestAnimationFrame = function(cb) {
              const id = nextId++;
              const delay = (document.hidden || window.__agyBgPaused) ? 500 : Math.max(0, 33 - (performance.now() - lastRun));
              const t = setTimeout(() => {
                timers.delete(id);
                if (document.hidden || window.__agyBgPaused) return;
                lastRun = performance.now();
                origRAF(cb);
              }, delay);
              timers.set(id, t);
              return id;
            };
            window.cancelAnimationFrame = function(id) {
              const t = timers.get(id);
              if (t !== undefined) {
                clearTimeout(t);
                timers.delete(id);
              } else {
                origCancelRAF(id);
              }
            };
          }
        })();
        """
    }

    static func buildBootstrapScript(performanceMode: Bool, compactMobile: Bool) -> String {
        let visual = buildVisualPreferencesJS(
            performanceMode: performanceMode,
            compactMobile: compactMobile
        )
        return """
        (() => {
          if (window.__agyMobileBootstrapped) return;
          window.__agyMobileBootstrapped = true;

          // Edge-to-edge viewport without Safari auto-zoom on input focus
          const ensureViewport = () => {
            let meta = document.querySelector('meta[name="viewport"]');
            if (!meta) {
              meta = document.createElement('meta');
              meta.name = 'viewport';
              (document.head || document.documentElement).appendChild(meta);
            }
            meta.content = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover';
          };
          if (document.head) ensureViewport();
          else document.addEventListener('DOMContentLoaded', ensureViewport, { once: true });

          // Intercept blob: and data: downloads that WKWebView drops silently
          document.addEventListener('click', async (ev) => {
            const a = ev.target && ev.target.closest ? ev.target.closest('a[download], a[href^="blob:"], a[href^="data:"]') : null;
            if (!a) return;
            const href = a.getAttribute('href') || '';
            if (!href.startsWith('blob:') && !href.startsWith('data:')) return;
            ev.preventDefault();
            ev.stopPropagation();
            try {
              const resp = await fetch(href);
              const blob = await resp.blob();
              const dataURL = await new Promise((resolve, reject) => {
                const reader = new FileReader();
                reader.onloadend = () => resolve(reader.result || '');
                reader.onerror = reject;
                reader.readAsDataURL(blob);
              });
              const filename = a.getAttribute('download') || 'download';
              window.webkit.messageHandlers.agyDownload.postMessage({
                filename: filename,
                mimeType: blob.type || 'application/octet-stream',
                dataURL: dataURL
              });
            } catch (e) {}
          }, true);
        })();
        \(visual)
        """
    }

    static func buildVisualPreferencesJS(performanceMode: Bool, compactMobile: Bool) -> String {
        var css = """
        html, body, #root, #app {
          width: 100% !important;
          max-width: 100vw !important;
          min-height: 100% !important;
          margin: 0 !important;
          background-color: #1c1d1f !important;
          -webkit-text-size-adjust: 100% !important;
          -webkit-tap-highlight-color: transparent !important;
          overscroll-behavior-y: contain;
          overflow-x: hidden !important;
        }
        input, textarea, [contenteditable="true"] {
          font-size: 16px !important;
        }
        button, a, [role="button"] {
          touch-action: manipulation;
        }
        """

        if performanceMode {
            // Hard-kill continuous GPU animations, blurs, filters, and shadow repaints
            css += """
            *, *::before, *::after {
              animation: none !important;
              animation-duration: 0s !important;
              transition: none !important;
              backdrop-filter: none !important;
              -webkit-backdrop-filter: none !important;
              filter: none !important;
              box-shadow: none !important;
              scroll-behavior: auto !important;
            }
            pre, code, [class*="scroll"], [class*="Scroll"] {
              -webkit-overflow-scrolling: touch !important;
            }
            """
        }

        if compactMobile {
            css += """
            ::-webkit-scrollbar {
              width: 2px;
              height: 2px;
            }
            """
        }

        let escaped = css
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "\n", with: "\\n")

        return """
        (() => {
          const inject = () => {
            let el = document.getElementById('agy-mobile-opt-css');
            if (!el) {
              el = document.createElement('style');
              el.id = 'agy-mobile-opt-css';
              (document.head || document.documentElement).appendChild(el);
            }
            el.textContent = `\(escaped)`;
          };
          if (document.head || document.documentElement) inject();
          else document.addEventListener('DOMContentLoaded', inject, { once: true });
        })();
        """
    }
}

struct RemoteWebView: UIViewRepresentable {
    @ObservedObject var controller: RemoteWebController
    let initialURL: String
    let performanceMode: Bool
    let compactMobile: Bool
    let zoomPercent: Int
    let desktopUserAgent: Bool

    static let charcoalUIColor = UIColor(red: 28.0/255.0, green: 29.0/255.0, blue: 31.0/255.0, alpha: 1.0)

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.allowsInlineMediaPlayback = true
        cfg.allowsAirPlayForMediaPlayback = false
        cfg.allowsPictureInPictureMediaPlayback = false
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        cfg.dataDetectorTypes = []
        cfg.suppressesIncrementalRendering = false
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        cfg.defaultWebpagePreferences.preferredContentMode = desktopUserAgent ? .desktop : .mobile

        let ucc = WKUserContentController()
        let startScript = RemoteWebController.buildBatteryStartScript(performanceMode: performanceMode)
        if !startScript.isEmpty {
            ucc.addUserScript(WKUserScript(source: startScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        let bootstrap = RemoteWebController.buildBootstrapScript(
            performanceMode: performanceMode,
            compactMobile: compactMobile
        )
        ucc.addUserScript(WKUserScript(source: bootstrap, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        ucc.add(context.coordinator, name: "agyDownload")
        ucc.add(context.coordinator, name: "agyMedia")
        cfg.userContentController = ucc

        let webView = CleanWKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = false
        webView.isOpaque = true
        webView.backgroundColor = Self.charcoalUIColor
        webView.underPageBackgroundColor = Self.charcoalUIColor
        webView.scrollView.backgroundColor = Self.charcoalUIColor
        webView.scrollView.bounces = true
        webView.scrollView.alwaysBounceHorizontal = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.pageZoom = CGFloat(max(75, min(125, zoomPercent))) / 100.0
        webView.hideKeyboardAccessoryBar()

        webView.customUserAgent = desktopUserAgent
            ? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
            : "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

        context.coordinator.observe(webView)
        controller.webView = webView

        if let url = URL(string: initialURL) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let expectedUA = desktopUserAgent
            ? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
            : "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        if webView.customUserAgent != expectedUA {
            webView.customUserAgent = expectedUA
            webView.reload()
        }
        controller.applyVisualPreferences(
            performanceMode: performanceMode,
            compactMobile: compactMobile,
            zoomPercent: zoomPercent
        )
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
        let controller: RemoteWebController
        private var observations: [NSKeyValueObservation] = []
        private var activeDownloadDest: URL?

        init(controller: RemoteWebController) {
            self.controller = controller
        }

        func observe(_ webView: WKWebView) {
            observations = [
                webView.observe(\.isLoading, options: .new) { [weak self] wv, _ in
                    Task { @MainActor in self?.controller.isLoading = wv.isLoading }
                },
                webView.observe(\.estimatedProgress, options: .new) { [weak self] wv, _ in
                    Task { @MainActor in self?.controller.estimatedProgress = wv.estimatedProgress }
                },
                webView.observe(\.canGoBack, options: .new) { [weak self] wv, _ in
                    Task { @MainActor in self?.controller.canGoBack = wv.canGoBack }
                },
                webView.observe(\.canGoForward, options: .new) { [weak self] wv, _ in
                    Task { @MainActor in self?.controller.canGoForward = wv.canGoForward }
                },
                webView.observe(\.url, options: .new) { [weak self] wv, _ in
                    Task { @MainActor in self?.controller.currentURL = wv.url?.absoluteString ?? "" }
                },
                webView.observe(\.title, options: .new) { [weak self] wv, _ in
                    Task { @MainActor in
                        if let t = wv.title, !t.isEmpty {
                            self?.controller.pageTitle = t
                        }
                    }
                }
            ]
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            (webView as? CleanWKWebView)?.hideKeyboardAccessoryBar()
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            if !navigationResponse.canShowMIMEType {
                decisionHandler(.download)
                return
            }
            if let http = navigationResponse.response as? HTTPURLResponse,
               let disp = http.value(forHTTPHeaderField: "Content-Disposition"),
               disp.lowercased().contains("attachment") {
                decisionHandler(.download)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        func download(
            _ download: WKDownload,
            decideDestinationUsing response: URLResponse,
            suggestedFilename: String,
            completionHandler: @escaping (URL?) -> Void
        ) {
            let safeName = suggestedFilename.isEmpty ? "download.bin" : suggestedFilename
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AgyDownloads", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent("\(Int(Date().timeIntervalSince1970))_\(safeName)")
            activeDownloadDest = dest
            Task { @MainActor in
                controller.downloadStatus = "Downloading \(safeName)..."
            }
            completionHandler(dest)
        }

        func downloadDidFinish(_ download: WKDownload) {
            let dest = activeDownloadDest
            Task { @MainActor in
                controller.downloadStatus = nil
                if let dest {
                    controller.downloadedFileURL = dest
                    AgyTheme.hapticSuccess()
                }
            }
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            Task { @MainActor in
                controller.downloadStatus = nil
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let dict = message.body as? [String: Any] else { return }

            switch message.name {
            case "agyDownload":
                guard let dataURL = dict["dataURL"] as? String,
                      let data = Self.decodeDataURL(dataURL) else { return }
                let filename = (dict["filename"] as? String)?.isEmpty == false ? (dict["filename"] as! String) : "download"
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AgyDownloads", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = dir.appendingPathComponent("\(Int(Date().timeIntervalSince1970))_\(filename)")
                try? data.write(to: dest, options: .atomic)
                Task { @MainActor in
                    self.controller.downloadedFileURL = dest
                    AgyTheme.hapticSuccess()
                }

            case "agyMedia":
                let rawItems = dict["items"] as? [[String: Any]] ?? []
                var decoded: [ExtractedWebMedia] = []
                for item in rawItems {
                    guard let name = item["name"] as? String,
                          let dataURL = item["dataURL"] as? String,
                          let data = Self.decodeDataURL(dataURL) else { continue }
                    let mime = Self.extractMime(dataURL)
                    decoded.append(ExtractedWebMedia(name: name, mimeType: mime, data: data))
                }
                Task { @MainActor in
                    self.controller.extractedMedia = decoded
                    self.controller.isExtractingMedia = false
                    self.controller.showMediaGallery = true
                }

            default:
                break
            }
        }

        private static func decodeDataURL(_ raw: String) -> Data? {
            guard let comma = raw.firstIndex(of: ",") else { return nil }
            let b64 = String(raw[raw.index(after: comma)...])
            return Data(base64Encoded: b64, options: .ignoreUnknownCharacters)
        }

        private static func extractMime(_ raw: String) -> String {
            guard raw.hasPrefix("data:"),
                  let semi = raw.firstIndex(of: ";") else { return "image/png" }
            return String(raw[raw.index(raw.startIndex, offsetBy: 5)..<semi])
        }
    }
}
